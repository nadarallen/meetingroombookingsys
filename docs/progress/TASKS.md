# Tasks and project state: meetingroombookingsys

_Owner: coordinator. Read this first in every session. Detail goes in linked files, so keep this one short._

## Handoff
- **Goal right now:** get the user's approval for the polish plan (ADR 0001 is Proposed; D1–D8 are open with defaults, and **D2 is the important one**). Then brief Antigravity for **M0 only**.
- **Last verified state (2026-12-16, architect, on a scratch clone; the working tree was not modified):**
  - The repo holds 2 commits (`c36a859`). The scaffold docs are uncommitted, and so is the scaffold edit to `.gitignore`.
  - `flutter pub get` OK.
  - `flutter analyze`: 49 issues (1 error in the unused `analytics_service.dart:47`, 7 warnings, 41 infos).
  - `flutter test`: 1/1 pass.
  - `dart format`: 24 files would change.
  - `flutter build apk --release` **fails**: Android Studio's JBR is Java 25, and Gradle 8.12 doesn't support it (D6).
  - Secret scan of all history: the only key-shaped string is the Firebase Android API key in `google-services.json`, which is public by design. There are no service-account keys, private keys, keystores or `sk-` keys.
  - A **high**-severity finding: anyone can self-register as an admin, and the Firestore rules let any signed-in user write shared data (ARCHITECTURE §5, F2).
- **Next action:**
  1. The user answers D2 (the security fix) and confirms the defaults D1 and D3–D8.
  2. Do the user tasks U-3 (billing plan) and U-4 (key restriction). These can happen any time, and they need no code.
  3. Commit the docs.
  4. Brief Antigravity for M0: "STOP after M0, do not push".
- **Blockers:**
  - Pending user approval.
  - M3-02 BLOCKED on D2.
  - Local APK build blocked on M0-01 (D6).

## Board

| ID | Task | Owner role | Owned paths | Status | Branch / result |
|---|---|---|---|---|---|
| T-001 | Requirements and brief | coordinator (architect draft) | docs/REQUIREMENTS.md, docs/PROJECT_BRIEF.md | review | drafted 2026-12-16 |
| T-002 | Research and critique | researcher → critic | job repo docs/research/mobile-dotnet-project-ideas*.md | done | critique §6 row 1 |
| T-003 | Architecture, security review, ADR, plan | architect | docs/ARCHITECTURE.md, docs/API_CONTRACTS.md, docs/decisions/, docs/plans/, AGENTS.md | pending user approval | ADR 0001 Proposed |
| M0 | Baseline: toolchain, analyzer, format, licence (M0-01..04) | implementation (Antigravity) | see the plan | todo | — |
| M1 | Tests: unit, widget, integration, coverage (M1-01..08) | implementation | test/**, integration_test/**, tool/**, seams listed | todo | — |
| M2 | CI and secret scan (M2-01..02) | implementation | .github/**, tool/** | todo | — |
| M3 | Security docs, (D2) rules hardening, key hygiene (M3-01..03) | implementation | SECURITY.md, firestore.rules, firestore-tests/**, listed lib files | todo (M3-02 blocked on D2) | — |
| M4 | Signed release (M4-01..03) | implementation | android/app/build.gradle.kts (signing), .github/workflows/release.yml | todo | — |
| M5 | README, media, LEARNING (M5-01..03) | implementation (+ user U-7) | README.md (prepend), docs/media/**, docs/LEARNING.md | todo | — |
| U-1..U-7 | Keystore, secrets, billing check, key restriction, push and tag, deploy rules, demo account | **user** | — | todo | see the plan |

Status values: todo · in progress · review · done · blocked · pending user approval

## Open decisions (from the plan)
- D1 licence (default MIT)
- **D2 security fix (blocked; recommended yes)**
- D3 billing plan (the user checks)
- D4 restrict the API key (user action; no history rewrite)
- D5 no Maps key in the release
- D6 Gradle/AGP upgrade vs JDK 17
- D7 leave the template functions
- D8 keep the applicationId

## Done

| ID | Task | Result |
|---|---|---|

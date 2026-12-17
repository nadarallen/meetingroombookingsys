# Tasks and project state: meetingroombookingsys

_Owner: coordinator. Read this first in every session. Detail goes in linked files, so keep this one short._

## Handoff
- **Goal right now:** M2 (CI, secret scan, `rules` job, M3-03 hygiene step), then M4, M5.
- **Decisions (user, 2026-12-16):** D2 = YES (user deploys rules, U-6). D6 = default. D1 = MIT, "Allen Salmo". D3–D5, D7, D8 = defaults. Antigravity RESUMED.
- **Last verified state (2026-12-17, coordinator, local main = M0+M1+M3):** format 0 changed; analyze 0 errors/warnings; `flutter test -j 2` 112/112; rules tests 18/18 (`demo-mrbs`). M3 security review PASS WITH NOTES (`reviews/m3-security.md`). APK build and integration test UNVERIFIED.
- **User actions for U-6:** deploy rules, then audit `users` for unexpected `role == 'admin'` accounts (N1: old rules let anyone register as admin).
- **Known gaps (reviewer N5):** bookings have no key allow-list or status control; double-booking check is client-side only.
- **Next action:** M2 delegation. **Do not push** until the user answers about the home path in unpushed commit `70119c5`.
- **Blockers:** push approval. CI does not exist until M2.

## Board

| ID | Task | Owner role | Owned paths | Status | Branch / result |
|---|---|---|---|---|---|
| T-001 | Requirements and brief | coordinator (architect draft) | docs/REQUIREMENTS.md, docs/PROJECT_BRIEF.md | review | drafted 2026-12-16 |
| T-002 | Research and critique | researcher → critic | job repo docs/research/mobile-dotnet-project-ideas*.md | done | critique §6 row 1 |
| T-003 | Architecture, security review, ADR, plan | architect | docs/ARCHITECTURE.md, docs/API_CONTRACTS.md, docs/decisions/, docs/plans/, AGENTS.md | done | approved to start 2026-12-16 |
| M0 | Baseline: toolchain, analyzer, format, licence (M0-01..04) | implementation (Antigravity) | see the plan | done | merged to local `main` (`9750308`), QA PASS |
| M1 | Tests: unit, widget, integration, coverage (M1-01..08) | implementation (Antigravity) | test/**, integration_test/**, tool/**, seams listed | done \| M1-01..08 done; 109/109 tests pass; covered-set 80.9% (min 70), all 42.6% (min 30); integration UNVERIFIED |
| M2 | CI and secret scan (M2-01..02) | implementation | .github/**, tool/** | done | M2-01..02 done; CI workflow + Dependabot + secret scan |
| M3 | Security docs, (D2) rules hardening, key hygiene (M3-01..03) | implementation | SECURITY.md, firestore.rules, firestore-tests/**, listed lib files | done \| M3-01..02 done (111 Flutter tests, 18 emulator rules tests); M3-03 deferred to M2; APK UNVERIFIED |
| M4 | Signed release (M4-01..03) | implementation | android/app/build.gradle.kts (signing), .github/workflows/release.yml | todo | — |
| M5 | README, media, LEARNING (M5-01..03) | implementation (+ user U-7) | README.md (prepend), docs/media/**, docs/LEARNING.md | todo | — |
| U-1..U-7 | Keystore, secrets, billing check, key restriction, push and tag, deploy rules, demo account | **user** | — | todo | see the plan |

Status values: todo · in progress · review · done · blocked · pending user approval

## Open decisions (from the plan)
- D1 licence: MIT, "Allen Salmo" (default accepted)
- **D2 security fix: ANSWERED YES (user, 2026-12-16)**
- D3 billing plan (the user checks)
- D4 restrict the API key (user action; no history rewrite)
- D5 no Maps key in the release
- D6: upgrade Gradle/AGP/Kotlin (default accepted)
- D7 leave the template functions
- D8 keep the applicationId

## Done

| ID | Task | Result |
|---|---|---|

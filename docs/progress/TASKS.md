# Tasks and project state: meetingroombookingsys

_Owner: coordinator. Read this first in every session. Detail goes in linked files, so keep this one short._

## Handoff
- **Goal right now:** security first: M3-01 and M3-02 (Antigravity), then M2 CI (including the `rules` job and the M3-03 step), then M4, M5.
- **Decisions (user, 2026-12-16):** D2 = YES (fix admin self-registration, harden rules; user deploys, U-6). D6 = default. D1 = MIT, holder "Allen Salmo". D3–D5, D7, D8 = documented defaults. ADR 0001 approved. Antigravity HOLD lifted (explicit RESUME).
- **Order change:** M3-01/02 run before M2 (user asked for security early); their `ci.yml` parts move into the M2 delegation.
- **Last verified state (2026-12-16, coordinator, main = M0 + M1):** format 0 changed; analyze 0 errors/warnings (41 infos); `flutter test --coverage` 109/109; coverage covered set >= 70 and overall 42.6% (min 30). M1 QA review: PASS WITH NOTES (`reviews/m1-tests.md`). Integration test and M1 APK build UNVERIFIED (no device).
- **HOLD (2026-12-16 11:30Z):** Antigravity five-hour quota at 0% (weekly 41%). Resets 2026-12-16T13:14Z. No retries before then.
- **Partial M3 work (unreviewed, not merged, keep this worktree):** branch `t3/firestore-rules-hardening-m3`. M3-01 committed (`6746703`: SECURITY.md, banner; check its F2 status does not claim "fixed" early). M3-02 uncommitted: firestore.rules, firestore-tests/, app_router, register_page and their tests. No acceptance command has been confirmed for either.
- **Next action:** after the reset, brief Antigravity to finish M3-02 in that worktree's state (a new child starts from main, so tell it where the uncommitted files are, or commit them as WIP first), then verify, QA security review, merge. Then M2 (with the `rules` CI job and M3-03).
- **Blockers:** `git push origin main` was blocked by auto mode; needs the user's approval (commit `70119c5` has a local home path in history). CI does not exist until M2.

## Board

| ID | Task | Owner role | Owned paths | Status | Branch / result |
|---|---|---|---|---|---|
| T-001 | Requirements and brief | coordinator (architect draft) | docs/REQUIREMENTS.md, docs/PROJECT_BRIEF.md | review | drafted 2026-12-16 |
| T-002 | Research and critique | researcher → critic | job repo docs/research/mobile-dotnet-project-ideas*.md | done | critique §6 row 1 |
| T-003 | Architecture, security review, ADR, plan | architect | docs/ARCHITECTURE.md, docs/API_CONTRACTS.md, docs/decisions/, docs/plans/, AGENTS.md | done | approved to start 2026-12-16 |
| M0 | Baseline: toolchain, analyzer, format, licence (M0-01..04) | implementation (Antigravity) | see the plan | done | merged to local `main` (`9750308`), QA PASS |
| M1 | Tests: unit, widget, integration, coverage (M1-01..08) | implementation (Antigravity) | test/**, integration_test/**, tool/**, seams listed | review | M1-01..08 done; 109/109 tests pass; covered-set 80.9% (min 70), all 42.6% (min 30); integration UNVERIFIED |
| M2 | CI and secret scan (M2-01..02) | implementation | .github/**, tool/** | todo | — |
| M3 | Security docs, (D2) rules hardening, key hygiene (M3-01..03) | implementation | SECURITY.md, firestore.rules, firestore-tests/**, listed lib files | blocked | quota; partial on t3/firestore-rules-hardening-m3 |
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

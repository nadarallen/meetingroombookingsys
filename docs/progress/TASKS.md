# Tasks and project state: meetingroombookingsys

_Owner: coordinator. Read this first in every session. Detail goes in linked files, so keep this one short._

## Handoff
- **Goal right now:** M4 (signed release) is next; PAUSED on the portfolio coordinator's instruction (Antigravity slots go to other projects). Resume only on "GO" from the portfolio thread.
- **Decisions (user, 2026-12-16):** D2 = YES (user deploys rules, U-6). D6 = default. D1 = MIT. D3–D5, D7, D8 = defaults.
- **Last verified state (2026-12-17, local main = M0+M1+M2+M3):** format clean; analyze 0 errors/warnings; flutter tests 112/112; coverage covered-set 81.0%, overall 44.9%; rules tests 18/18; secret scan and hygiene tests pass. UNVERIFIED: APK build, integration test, actionlint, any real CI run. `functions/` lint and tsc fail on the template (D7); the CI `functions` job is `continue-on-error`.
- **User actions:** U-6 deploy rules, then audit `users` for unexpected `role == 'admin'` accounts. U-1..U-5, U-7 per the plan.
- **Next action:** M4-01..03 brief (signing, release workflow, v1.0.0 changelog). Then M5.
- **Blockers:** push of `main` awaits the user (unpushed commit `70119c5` has a local home path in history). First real CI run happens only after a push.

## Board

| ID | Task | Owner role | Owned paths | Status | Branch / result |
|---|---|---|---|---|---|
| T-001 | Requirements and brief | coordinator (architect draft) | docs/REQUIREMENTS.md, docs/PROJECT_BRIEF.md | review | drafted 2026-12-16 |
| T-002 | Research and critique | researcher → critic | job repo docs/research/mobile-dotnet-project-ideas*.md | done | critique §6 row 1 |
| T-003 | Architecture, security review, ADR, plan | architect | docs/ARCHITECTURE.md, docs/API_CONTRACTS.md, docs/decisions/, docs/plans/, AGENTS.md | done | approved to start 2026-12-16 |
| M0 | Baseline: toolchain, analyzer, format, licence (M0-01..04) | implementation (Antigravity) | see the plan | done | merged to local `main` (`9750308`), QA PASS |
| M1 | Tests: unit, widget, integration, coverage (M1-01..08) | implementation (Antigravity) | test/**, integration_test/**, tool/**, seams listed | done \| M1-01..08 done; 109/109 tests pass; covered-set 80.9% (min 70), all 42.6% (min 30); integration UNVERIFIED |
| M2 | CI and secret scan (M2-01..02) | implementation | .github/**, tool/** | done | M2-01..02 done; CI workflow + Dependabot + secret scan |
| M3 | Security docs, (D2) rules hardening, key hygiene (M3-01..03) | implementation | SECURITY.md, firestore.rules, firestore-tests/**, listed lib files | done \| M3-01..03 done (check_no_ai_defines.sh wired in CI; APK UNVERIFIED) |
| M4 | Signed release (M4-01..03) | implementation | android/app/build.gradle.kts (signing), .github/workflows/release.yml | in progress | M4-01, M4-02 done (verify_release tests pass; actionlint not installed) |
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

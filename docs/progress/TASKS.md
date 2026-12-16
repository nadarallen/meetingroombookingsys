# Tasks and project state: meetingroombookingsys

_Owner: coordinator. Read this first in every session. Detail goes in linked files, so keep this one short._

## Handoff
- **Goal right now:** M1 (Tests: unit, widget, integration, coverage gate — M1-01..08) via Antigravity. **STOP after M1.**
- **Decisions (user, 2026-12-16):** D2 = YES (fix admin self-registration, harden rules; user deploys, U-6). D6 = default (upgrade Gradle/AGP/Kotlin). D1 = MIT, holder "Allen Salmo". D3–D5, D7, D8 = documented defaults. ADR 0001 approved for the polish start.
- **Last verified state (2026-12-16, Antigravity, M1-01..08):** `dart format --output=none --set-exit-if-changed .` 94 files (0 changed); `flutter analyze --no-fatal-infos` 0 errors, 0 warnings (41 pre-existing infos); `flutter test --coverage` 96/96 passed; `A-COV` covered-set gate FAILED at `65.6% (min 70)` (exit 1); `A-COV` overall gate PASSED at `37.2% (min 30)` (exit 0); `integration_test/app_flow_test.dart` UNVERIFIED (no Android emulator/supported device on host).
- **Next action:** Coordinator decides on M1-08 covered-set coverage gate (`65.6%` vs `70%`; top gaps: `analytics_service.dart` 19.1%, `room_map_view_model.dart` 0.0%, `database_sync_manager.dart` 44.5%, `booking_view_model.dart` 52.2%) → `qa-reviewer` (`docs/progress/reviews/m1-tests.md`) → ask the user before fast-forwarding `main`. Never push without the user's explicit OK (public repo).
- **Blockers:** `A-COV` covered-set gate measured `65.6%` (< `70%` threshold; threshold not lowered per rule); `integration_test/app_flow_test.dart` UNVERIFIED (no AVD/device).

## Board

| ID | Task | Owner role | Owned paths | Status | Branch / result |
|---|---|---|---|---|---|
| T-001 | Requirements and brief | coordinator (architect draft) | docs/REQUIREMENTS.md, docs/PROJECT_BRIEF.md | review | drafted 2026-12-16 |
| T-002 | Research and critique | researcher → critic | job repo docs/research/mobile-dotnet-project-ideas*.md | done | critique §6 row 1 |
| T-003 | Architecture, security review, ADR, plan | architect | docs/ARCHITECTURE.md, docs/API_CONTRACTS.md, docs/decisions/, docs/plans/, AGENTS.md | done | approved to start 2026-12-16 |
| M0 | Baseline: toolchain, analyzer, format, licence (M0-01..04) | implementation (Antigravity) | see the plan | done | merged to local `main` (`9750308`), QA PASS |
| M1 | Tests: unit, widget, integration, coverage (M1-01..08) | implementation (Antigravity) | test/**, integration_test/**, tool/**, seams listed | review | M1-01..08 implemented; 96/96 tests pass; covered-set 65.6% (<70%), all 37.2% (>=30%); integration UNVERIFIED |
| M2 | CI and secret scan (M2-01..02) | implementation | .github/**, tool/** | todo | — |
| M3 | Security docs, (D2) rules hardening, key hygiene (M3-01..03) | implementation | SECURITY.md, firestore.rules, firestore-tests/**, listed lib files | todo (D2 = yes) | — |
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

# Tasks and project state: meetingroombookingsys

_Owner: coordinator. Read this first in every session. Detail goes in linked files, so keep this one short._

## Handoff
- **Date:** 2026-12-28.
- **State:** M8 final review (`docs/progress/reviews/m8-final.md`) four minor findings fixed (ML site time, broadcast scheduler site time, room edit dialog `mounted` guard, Home 200% text FAB bottom padding).
- **Review:** `docs/progress/reviews/m6.md` rejected `9924f1f`; client and rules fixes are committed.
- **Slot integrity:** ADR 0002 accepted by Allen 2026-12-25; rules and client built, B2 and B3 closed pending review.
- **Second review:** `docs/progress/reviews/m6-slot-integrity.md` and `m6-slot-integrity-security.md`; findings fixed in M6-10. Screen check: `m6-ui.md`, fixed in M6-11. Re-reviews approve; their last findings are fixed in M6-12.
- **Next action:** Allen lifted the pause on 2026-12-26: build an own backend (M7, ADR 0003, contract section 6), then revise the UI (M8), on `t3/mrbs-m7-api`. Firestore, rules and slot-document work has ended.
- **User actions (still open):** U-1..U-6 per `docs/RELEASING.md` (U-6, the rules deploy, is on hold) and U-7 (demo account).
- **Constraint:** Do not push, merge, or deploy without Allen's OK.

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
| M4 | Signed release (M4-01..03) | implementation | android/app/build.gradle.kts (signing), .github/workflows/release.yml | done | M4-01..03 done; awaiting coordinator review |
| M5 | README, media, LEARNING (M5-01..03) | implementation (+ user U-7) | README.md (prepend), docs/media/**, docs/LEARNING.md | in progress | M5-01 user-assisted: pending U-7; M5-02, M5-03 done; awaiting final QA | — |
| M6 | Three gaps and UI P1 (M6-00..06) | implementation | see the plan | review | M6-00..12 built and reviewed; push waits for Allen |
| M7 | Own backend and app move (M7-01..08) | implementation | see the plan | done | `t3/mrbs-m7-api`, M7-01 to M7-08 built, review done |
| M8 | UI revision | implementation | see the plan | done | M8-01 to M8-05 built and reviewed (`docs/progress/reviews/m8-ui.md`); review fixes in; nothing pushed or deployed; not tested on a phone |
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

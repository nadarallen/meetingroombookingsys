# Tasks and project state: meetingroombookingsys

_Owner: coordinator. Read this first in every session. Detail goes in linked files, so keep this one short._

## Handoff
- **Goal right now:** M6 (three gaps and UI P1) on `t3/mrbs-m4-m5`; M6-00..M6-03 complete, ready for M6-04.
- **Decisions (user, 2026-12-16):** D2 = YES (user deploys rules, U-6). D6 = default. D1 = MIT. D3–D5, D7, D8 = defaults.
- **Last verified state (2026-12-23, `t3/mrbs-m4-m5` = M6-03):** M6-00..M6-03 complete: contracts (`e08dcfd`), rules (`74602f4`), sync outbox (`d03ae53`), and slot locks + confirmation flow (M6-03). `dart format --output=none --set-exit-if-changed lib test` clean; `flutter analyze --no-fatal-infos` 0 errors/warnings (41 pre-existing infos); `flutter test --concurrency=2 --coverage` 157/157 passed; coverage 84.1% (min 70) / 54.9% (min 30); `cd firestore-tests && npm test` 26/26 passed. UNVERIFIED: `A-APK` not re-run in M6-00..M6-03 (not in task acceptance), `actionlint` (not installed), integration test on emulator, real tag release run (awaits U-1, U-2, U-4, U-5, U-6). `functions/` lint and tsc fail on the template (D7); the CI `functions` job is `continue-on-error`.
- **User actions:** U-1..U-6 per `docs/RELEASING.md` (save live rules, `firebase deploy --only firestore:rules`, audit admins, enable secret scanning/push protection/immutable releases, set `MRBS_*` secrets + `MRBS_CERT_SHA256` var, push tag). U-7 in M5.
- **Next action:** M6-04 (admin routes, roles and settings). M5-01 remains user-assisted: pending U-7.
- **Fixed (2026-12-23):** `Booking.fromCloudMap` and `AppUser.fromCloudMap` now convert Firestore `Timestamp` values; a FirestoreService read-back test checks start and end times. Other defects are listed in README "Limitations".
- **Three gaps fixed (2026-12-23):** queued deletes are sent as deletes; accepted bookings are `confirmed`; `/admin/users` and `/admin/analytics` are routed and the Settings tile is gone. flutter tests 129/129, analyze 41 infos (baseline). M6-02..M6-04 build on this code (M6-04 wants tab deep links and `/admin/settings`).
- **Blockers:** none (remote `main` is pushed and CI has run; signed tag release awaits user actions U-1..U-6).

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
| M6 | Three gaps and UI P1 (M6-00..06) | implementation | see the plan | in progress | M6-00..03 done; next M6-04 |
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

# 0001: Test, CI and release strategy for the polish pass

- **Status:** Proposed
- **Date:** 2026-12-16
- **Deciders:** the user (approval), the coordinator, the architect
- **Requirements:** QT-1..QT-8, CI-1..CI-7, SEC-1..SEC-5
- **Evidence:**
  - `job-agent repo (private, local): docs/research/mobile-dotnet-project-ideas-critique.md` §6, row 1
  - the architect's baseline run (analyze, test, format, build) and secret scan on 2026-12-16 (`docs/ARCHITECTURE.md` §1 and §5)
  - `pub add` of the test dependencies resolved against the current lockfile

## Context
The app is feature-rich but has 1 test, no CI and no release. The goal is maximum evidence for minimum change in 3–5 days, keeping the existing code intact. Three choices matter:
1. how to test Firebase-dependent code
2. how to run integration tests
3. how to sign and distribute the APK

## Options considered

### A. Firebase in tests

| Option | Security | Cost | Complexity | Scalability | Maintainability | Effort |
|---|---|---|---|---|---|---|
| A1 Fakes (`fake_cloud_firestore`, `firebase_auth_mocks`) | 5: no credentials, no network | 5 | 4 | 4 | 4: popular, but not first-party | 4 |
| A2 Firebase Emulator Suite for the Dart tests | 5: the `demo-` project needs no credentials | 5 | 2: Java and the emulator in every run, plus platform-channel setup | 4 | 3 | 2 |
| A3 A live test Firebase project | 2: needs CI credentials, and the tests mutate real data | 3: uses quota | 3 | 3 | 2: flaky | 3 |

- A1 is fast and runs offline, which is enough for the view models, services and sync logic.
- A2 has higher fidelity, but it's too heavy for 3–5 days. Use it **only** for the security rules (job `rules`, D2), where nothing else can test them.
- A3 is rejected: it puts secrets in CI and makes the tests mutate shared data.

### B. Integration tests

| Option | Security | Cost | Complexity | Scalability | Maintainability | Effort |
|---|---|---|---|---|---|---|
| B1 `integration_test` with fakes, run locally; a CI job on manual dispatch only | 5 | 5: the free runner minutes are used only on demand | 3 | 3 | 4 | 4 |
| B2 An emulator job on every push | 5 | 4: slow (≥ 10 minutes) and flaky | 2 | 3 | 2 | 3 |
| B3 None | 5 | 5 | 5 | 1 | 3 | 5 |

- B1 meets "where feasible" without making every push slow.
- B2 is too flaky and slow.
- B3 misses the brief.

### C. Signing and distribution

| Option | Security | Cost | Complexity | Scalability | Maintainability | Effort |
|---|---|---|---|---|---|---|
| C1 Keystore in GitHub secrets, a tag-triggered release workflow, a checksum and the certificate fingerprint | 4: the secret exists only in CI and an offline backup; a leak is limited to this app | 5: free on public repos | 3 | 4 | 5: reproducible | 4 |
| C2 Sign locally and upload by hand | 4 | 5 | 4 | 2 | 2: not reproducible, and the key ends up on the dev box | 5 |
| C3 Debug-signed APK | 1: anyone can sign an "update" with the shared debug key | 5 | 5 | 2 | 3 | 5 |
| C4 Play Store | 4 | 1: US$25 fee (violates free-tier-only) | 3 | 5 | 4 | 3 |

- C1 is what the brief asks for, and it's a good interview story.
- C2 is acceptable as a fallback if the user won't put the keystore in CI.
- C3 is unsafe for public distribution.
- C4 is excluded by the budget.

## Decision
- **A1** for the Dart tests, plus **A2 only for the Firestore rules** (gated on D2).
- **B1** for integration tests.
- **C1** for signing and distribution, publishing to GitHub Releases.
- Test seams are additive only (QT-8).
- The format and analyzer cleanup (M0) is behaviour-preserving and lands as separate, reviewable commits.

## When to pick otherwise
- **C2** if the user prefers not to store the keystore in GitHub, even encrypted.
- **B2** if a reviewer specifically wants on-device CI.
- **A2 for everything** if the sync logic grows server-side behaviour (transactions, triggers) that fakes can't model.

## Consequences
- **Positive:**
  - visible quality signals (CI badge, coverage, signed release)
  - no secrets in the repo
  - offline, fast tests
- **Negative / accepted risks:**
  - The fakes may diverge from real Firestore semantics (transactions, the offline cache), so the rules tests and a manual smoke test on a device partly cover this.
  - A lost keystore means users can't upgrade in place (the user keeps an offline backup).
  - A Gradle or AGP upgrade may be needed for the Java 25 host (D6).
- **Follow-up tasks:** M0-01..M5-03 in `docs/plans/IMPLEMENTATION_PLAN.md`.

## Rejected alternatives
- Rewriting history to remove `google-services.json`. The key is public by design, and restricting it (U-4) is the real fix. A rewrite breaks clones and is forbidden by the brief.
- Moving to Riverpod or Bloc for testability. That's a rewrite, and out of scope.

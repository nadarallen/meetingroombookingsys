# Project Brief: meetingroombookingsys (polish pass)

_Owner: coordinator. Written by the architect on 2026-12-16 from the user-approved portfolio set. Changes need the user's approval._

- **Purpose:** turn the user's existing Flutter meeting-room booking app into credible mobile evidence for a portfolio, **without rewriting it**. It already has:
  - Firebase Auth with Firestore profiles
  - offline-first SQLite plus Firestore sync
  - FCM and local notifications
  - Google Maps
  - admin pages and an optional AI concierge

  What it lacks is proof of quality and a way to install it. This pass adds tests, CI, a signed APK on GitHub Releases, a README with screenshots and a GIF, and a licence. It also documents and plans fixes for the security findings in `docs/ARCHITECTURE.md` §5.
- **Users and stakeholders:**
  - Recruiters and interviewers, who read the README, install the APK and look at the tests and CI.
  - The user, who owns the project and is targeting junior roles.
  - Google Antigravity writes the code and tests, and Claude plans and reviews.
- **Deliverables:**
  1. Unit, widget and integration tests, with coverage reported in CI.
  2. GitHub Actions CI (analyze, format, test, coverage gate, release APK build, Cloud Functions lint and build).
  3. A release workflow that publishes a signed APK and a SHA-256 checksum on GitHub Releases, with the keystore only in CI secrets.
  4. README additions (screenshots, a GIF, a download link, how to verify the APK, honest limitations), a LICENSE, SECURITY.md and `docs/LEARNING.md`.
  5. Firestore-rules hardening and a fix for self-registered admin accounts. This is **gated on user decision D2**, because it changes existing behaviour.
- **Stack (existing, unchanged):**
  - Flutter app (`provider`, `go_router`, `sqflite`) with Firebase (Auth, Firestore, Storage, Messaging)
  - `google_maps_flutter`
  - Cloud Functions in TypeScript (**template only**: no functions are exported)

  The toolchain is pinned to Flutter 3.47.9 / Dart 3.13.7 (raised from 3.47.4 for GHSA-frr6-h895-5pxp).
- **Out of scope:**
  - new features and refactors beyond the minimal test seams
  - the iOS build, the Play Store and any web deploy
  - deploying anything to Firebase (the user does any `firebase deploy` themselves)
  - rewriting git history or changing the remote
  - shipping AI or Maps API keys in the release APK
- **Constraints:**
  - Timebox of 3–5 days of Antigravity time.
  - Free tier only: no Play Store fee, no paid APIs, and the Firebase Spark plan if possible (D3).
  - **Keep the existing README and code intact.** The plan only adds. The exceptions are the behaviour-preserving formatting and analyzer fixes (M0) and the D2-gated security fixes.
  - Linux host, so Android only.
  - Antigravity never pushes. One milestone at a time.
- **Sources:**
  - `job-agent repo (private, local): docs/research/mobile-dotnet-project-ideas-critique.md` §2 and §6, row 1 (binding)
  - the coordinator brief of 2026-12-16
  - the architect's code read and baseline run on 2026-12-16 (see the TASKS.md handoff)

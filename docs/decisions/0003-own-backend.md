# 0003 — Own backend: TypeScript, Fastify and PostgreSQL

- **Status:** Proposed. Allen asked for a scalable backend without realtime connections on 2026-12-26 and the local build is under way; the stack is the coordinator's choice and nothing is deployed.
- **Date:** 2026-12-26
- **Deciders:** user (approval), coordinator
- **Requirements:** double-booking prevention; offline booking (M6-02); the three confirmation modes; role, deactivation and own-bookings decisions of 2026-12-23
- **Supersedes:** 0002 once the app has moved (the database replaces the slot documents)
- **Evidence:** `docs/API_CONTRACTS.md` "HTTP API", the current sync code. No separate research or critique file.

## Context
The app talks to Firestore directly, so every business rule lives in security rules that are hard to express and test, and the app keeps open listeners. Allen does not want to stay on Firebase and does not need realtime updates.

## Options considered
| Option | Security | Cost | Complexity | Scalability | Maintainability | Notes |
|---|---|---|---|---|---|---|
| A. Node.js API + PostgreSQL (**chosen**) | Rules in one place, refused by the database too | Any container host and any PostgreSQL | Medium: we own accounts and operations | Stateless copies behind a load balancer | Ordinary typed code and SQL | No vendor lock-in |
| B. Supabase | Row-level security, similar difficulty to Firestore rules | Free tier pauses idle projects (unverified) | Low to start | Good | Rules split between SQL policies and functions | Another hosted vendor |
| C. Cloudflare Workers + D1 | Good | Low | Medium | Very good for reads | No exclusion constraint in SQLite | Overlap check needs own locking |

## Decision
Option A in `server/`. Fastify with JSON schemas, plain SQL migrations, `pg`, no ORM.
- **Double booking:** a PostgreSQL exclusion constraint on room and time range for `pending` and `confirmed` bookings. It holds for any number of server copies, without application locks.
- **Scale:** the server keeps no session or booking state in memory. Lists are paged by key, never by offset. Background work runs in one copy at a time through an advisory lock.
- **Accounts:** scrypt password hashes, 15-minute access tokens, refresh tokens stored only as hashes, replaced on every use, and the whole sign-in is revoked when an old one is used again.
- **No realtime:** the app asks when it opens, when it resumes, after a change and on pull to refresh.

## Consequences
- Positive: rules are testable code; no vendor SDKs in the app; hosting is a free choice.
- Negative / accepted: we run and back up a database. There is no email service, so a forgotten password needs a reset code from an admin. Rate limits are counted per server copy, except failed sign-ins, which are counted in the database. Room photos are stored in PostgreSQL (2 MB at most each) until object storage is worth it.
- Existing Firebase accounts and bookings are not moved. People register again.
- Follow-up tasks: M7 and M8 in `docs/plans/IMPLEMENTATION_PLAN.md`; choose a host; decide whether to add `flutter_secure_storage` for the refresh token.

## Rejected alternatives
- B: keeps the main drawback of Firebase, business rules inside access policies, with a new vendor.
- C: the database cannot refuse overlapping bookings by itself.

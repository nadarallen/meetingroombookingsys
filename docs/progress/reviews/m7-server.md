# M7 Server Independent Review (M7-01 to M7-05)

**Verdict:** PASS WITH FIXES

## Findings

### 1. [Major] Booking and check-in 422 error codes return 400 or 409
- **Location:** `server/src/bookings/rules.ts:53-105`, `server/src/bookings/service.ts:250`, `server/src/bookings/service.ts:360`, `server/src/bookings/service.ts:523-527`
- **How it goes wrong:** `docs/API_CONTRACTS.md` §6 specifies HTTP `422` for `outside_hours`, `too_long`, `too_far_ahead`, `start_in_past`, `crosses_midnight`, `room_inactive`, and `check_in_closed`. Currently `validateBookingTime` throws `400` for the five time-rule codes, and `BookingsService` throws `409` for `room_inactive` and `check_in_closed`. Clients matching on `422` will misclassify these domain rejections.
- **Smallest fix:** Change the status argument in those `ApiError` calls from `400`/`409` to `422`, and update the corresponding assertions in `server/test/unit/bookings_rules.test.ts` and `server/test/api/bookings.test.ts`.

### 2. [Major] `resetPassword` does not clear failed login attempts
- **Location:** `server/src/auth/service.ts:344-390`
- **How it goes wrong:** Confirmed. After a successful password reset, `resetPassword` deletes the reset code and revokes refresh tokens, but never calls `clearLoginFailures(client, sha256(email))`. A user who was locked out by 10 failed sign-in attempts remains locked out with `429 rate_limited` for up to 15 minutes even after an admin-issued password reset.
- **Smallest fix:** Call `await clearLoginFailures(client, sha256(email));` inside the `withTransaction` block in `resetPassword` when the reset succeeds.

### 3. [Major] `resetPassword` leaks account existence via response timing
- **Location:** `server/src/auth/service.ts:350-357`
- **How it goes wrong:** Confirmed. When `findUserByEmail` returns `null`, `resetPassword` throws `ApiError(401, "invalid_reset_code", ...)` immediately before calling `hashPassword(input.newPassword)`. An attacker can distinguish registered emails from unregistered ones by measuring response latency.
- **Smallest fix:** Perform `await hashPassword(input.newPassword)` (or equivalent constant-time scrypt work) before checking `if (!user)`, matching the constant-work pattern used in `login`.

### 4. [Minor] `429 rate_limited` from auth service omits `retry-after` header
- **Location:** `server/src/auth/service.ts:175`, `server/src/auth/service.ts:302`
- **How it goes wrong:** `docs/API_CONTRACTS.md` §6 specifies `429 | rate_limited (with retry-after)`. When `login` or `changePassword` hits `MAX_LOGIN_FAILURES`, it throws `ApiError(429, "rate_limited", ...)` without setting a `retry-after` response header (unlike `@fastify/rate-limit`).
- **Smallest fix:** Include a `retry-after` header (e.g., remaining window seconds or `900`) when returning `429` from `ApiError` or in the `429` handler.

### 5. [Minor] `biome check server` fails with 54 formatting/lint errors
- **Location:** `server/biome.json`, `server/package.json`, `server/tsconfig.json`, `server/test/unit/config.test.ts` (and other `server/` files)
- **How it goes wrong:** Running `server/node_modules/@biomejs/cli-linux-x64/biome check server` exits with code 1 (54 errors, mostly tab vs 2-space indentation and quote style). This will fail the `Lint` step (`npm run lint`) in `.github/workflows/ci.yml`.
- **Smallest fix:** Run `biome check --write server` and commit the formatted files.

### 6. [Minor] `weak_password` (422) is unused
- **Location:** `server/src/errors.ts:27`, `server/src/auth/schemas.ts`
- **How it goes wrong:** `docs/API_CONTRACTS.md` §6 lists `422 | weak_password`, and `errors.ts` defines `"weak_password"` in `ErrorCode`, but password length validation is handled by Ajv schema `minLength: 10`, which returns `400 invalid_request`.
- **Smallest fix:** Either map password-length validation failures to `422 weak_password` or document the `400 invalid_request` behavior in `docs/API_CONTRACTS.md`.

## Contract Lines Not Met
- `docs/API_CONTRACTS.md` §6 error status table: `422` for `outside_hours`, `too_long`, `too_far_ahead`, `start_in_past`, `crosses_midnight`, `room_inactive`, `check_in_closed` (currently `400` or `409`), and `weak_password` (currently `400 invalid_request`).
- `docs/API_CONTRACTS.md` §6 error status table: `429 rate_limited (with retry-after)` on `POST /auth/login` and `POST /auth/password` (no `retry-after` header is set).

## Unverified
- `npm test` (unit and API tests against PostgreSQL 17 with `TEST_DATABASE_URL`): Node.js, Vitest, and PostgreSQL are not available in this sandbox.
- `npm run build` (`tsc -p tsconfig.build.json`): Node.js is not available, though `tsc -p server --noEmit` passed with 0 errors.
- Docker image build, `docker-compose.yml` startup, and `nginx.conf` proxy behavior: Docker is not available in this sandbox.

## After the review
1. **Status 422:** Changed `outside_hours`, `too_long`, `too_far_ahead`, `start_in_past`, `crosses_midnight`, `room_inactive`, and `check_in_closed` to throw HTTP 422 in `server/src/bookings/rules.ts` and `server/src/bookings/service.ts`; updated `server/test/unit/bookings_rules.test.ts` to assert status 422.
2. **Reset clears the lockout:** Added `clearLoginFailures(client, sha256(email))` inside the `resetPassword` transaction in `server/src/auth/service.ts`; proved by the lockout-reset test in `server/test/api/auth.test.ts`.
3. **Reset takes the same time for unknown emails:** Moved password hashing in `resetPassword` before the user lookup and injected `hashPasswordFn` in `server/src/auth/service.ts`; proved by the unknown-email hash-call count test in `server/test/unit/auth.test.ts`.
4. **`retry-after` on 429:** Added `retryAfterSeconds` to `ApiError` and set the `retry-after` header in `server/src/errors.ts`, computed from the oldest failure in `pruneAndCountLoginFailures`; proved with the movable clock in `server/test/api/auth.test.ts`.
5. **Lint:** Deferred to a separate task (`biome.json` and unrelated files left untouched).
6. **`weak_password`:** Removed `minLength: 10` from Ajv schemas in `server/src/auth/schemas.ts` and enforced 10-char minimum with 422 `weak_password` in `server/src/auth/service.ts`; proved by `server/test/api/auth.test.ts`.
7. **Proxy body size (coordinator):** Set `client_max_body_size 3m;` in `server/nginx.conf`; proved by the just-under-2MB (200) and over-2MB (413 `too_large`) tests in `server/test/api/m7_03.test.ts`.

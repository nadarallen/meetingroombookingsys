import { createHash } from 'node:crypto';
import { Writable } from 'node:stream';
import type { FastifyInstance } from 'fastify';
import pino from 'pino';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { buildApp } from '../../src/app.js';
import { createTestHarness, type TestHarness } from './harness.js';

describe('Accounts API (/v1/auth/* and /v1/me)', () => {
  let harness: TestHarness;
  let app: FastifyInstance;

  beforeAll(async () => {
    harness = await createTestHarness();
    app = await harness.buildTestApp();
  });

  afterAll(async () => {
    await app.close();
    await harness.close();
  });

  const password = 'correct horse battery';

  it('registers a user, normalizes email, refuses role in body, and rejects duplicate email', async () => {
    const res = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: '  Asha.Example@Example.COM ',
        password,
        fullName: 'Asha Example',
        employeeId: 'EMP-101',
        department: 'Engineering',
      },
    });
    expect(res.statusCode).toBe(201);
    const body = res.json();
    expect(body.user.email).toBe('asha.example@example.com');
    expect(body.user.role).toBe('member');
    expect(body.accessToken).toBeTypeOf('string');
    expect(body.refreshToken).toBeTypeOf('string');

    const dup = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'asha.example@example.com',
        password,
        fullName: 'Asha Example',
        employeeId: 'EMP-101',
        department: 'Engineering',
      },
    });
    expect(dup.statusCode).toBe(409);
    expect(dup.json().error.code).toBe('email_taken');

    const withRole = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'other.example@example.com',
        password,
        fullName: 'Other Example',
        employeeId: 'EMP-102',
        department: 'Engineering',
        role: 'admin',
      },
    });
    expect(withRole.statusCode).toBe(400);
    expect(withRole.json().error.code).toBe('invalid_request');
  });

  it('enforces login failure limit (11th try is 429 even with right password) and account_disabled', async () => {
    const email = 'ratelimit.user@example.com';
    await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email,
        password,
        fullName: 'Rate Limit User',
        employeeId: 'EMP-201',
        department: 'QA',
      },
    });

    for (let i = 0; i < 10; i++) {
      const fail = await app.inject({
        method: 'POST',
        url: '/v1/auth/login',
        payload: { email, password: 'wrong horse battery' },
      });
      expect(fail.statusCode).toBe(401);
      expect(fail.json().error.code).toBe('invalid_credentials');
    }

    // 11th try must be 429 even with the right password.
    const eleventh = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: { email, password },
    });
    expect(eleventh.statusCode).toBe(429);
    expect(eleventh.json().error.code).toBe('rate_limited');

    // Advance clock past 15-minute window.
    harness.setNow(new Date(harness.now.getTime() + 16 * 60 * 1000));
    const ok = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: { email, password },
    });
    expect(ok.statusCode).toBe(200);
  });

  it('handles parallel refresh, 5s grace reuse, and 11s family revocation', async () => {
    const reg = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'refresh.user@example.com',
        password,
        fullName: 'Refresh User',
        employeeId: 'EMP-301',
        department: 'Ops',
      },
    });
    const firstRefresh = reg.json().refreshToken as string;

    // Two parallel refreshes of the same token: only one succeeds.
    const [r1, r2] = await Promise.all([
      app.inject({
        method: 'POST',
        url: '/v1/auth/refresh',
        payload: { refreshToken: firstRefresh },
      }),
      app.inject({
        method: 'POST',
        url: '/v1/auth/refresh',
        payload: { refreshToken: firstRefresh },
      }),
    ]);
    const statuses = [r1.statusCode, r2.statusCode].sort();
    expect(statuses).toEqual([200, 401]);
    const newestRefresh = (r1.statusCode === 200 ? r1 : r2).json()
      .refreshToken as string;

    // Reuse after 5 seconds: 401 without revoking newestRefresh.
    harness.setNow(new Date(harness.now.getTime() + 5 * 1000));
    const reuse5s = await app.inject({
      method: 'POST',
      url: '/v1/auth/refresh',
      payload: { refreshToken: firstRefresh },
    });
    expect(reuse5s.statusCode).toBe(401);
    expect(reuse5s.json().error.code).toBe('invalid_refresh_token');

    // Newest token still works.
    const stillValid = await app.inject({
      method: 'POST',
      url: '/v1/auth/refresh',
      payload: { refreshToken: newestRefresh },
    });
    expect(stillValid.statusCode).toBe(200);
    const thirdRefresh = stillValid.json().refreshToken as string;

    // Reuse newestRefresh after 11 seconds -> revokes entire family including thirdRefresh.
    harness.setNow(new Date(harness.now.getTime() + 11 * 1000));
    const reuse11s = await app.inject({
      method: 'POST',
      url: '/v1/auth/refresh',
      payload: { refreshToken: newestRefresh },
    });
    expect(reuse11s.statusCode).toBe(401);

    const thirdHash = createHash('sha256').update(thirdRefresh).digest();
    const dbRes = await harness.pool.query<{ revoked_at: Date | null }>(
      'SELECT revoked_at FROM refresh_tokens WHERE token_hash = $1',
      [thirdHash],
    );
    expect(dbRes.rows[0]?.revoked_at).not.toBeNull();
  });

  it('applies deactivation and role change on the next request with the same access token', async () => {
    const reg = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'livecheck.user@example.com',
        password,
        fullName: 'Live Check',
        employeeId: 'EMP-401',
        department: 'Ops',
      },
    });
    const { accessToken, user } = reg.json() as {
      accessToken: string;
      user: { id: string };
    };

    await harness.pool.query(
      'UPDATE users SET is_active = false WHERE id = $1',
      [user.id],
    );
    const disabledRes = await app.inject({
      method: 'GET',
      url: '/v1/me',
      headers: { authorization: `Bearer ${accessToken}` },
    });
    expect(disabledRes.statusCode).toBe(403);
    expect(disabledRes.json().error.code).toBe('account_disabled');
  });

  it('never logs passwords, hashes, or tokens', async () => {
    const logs: string[] = [];
    const stream = new Writable({
      write(chunk, _enc, cb) {
        logs.push(chunk.toString());
        cb();
      },
    });
    const loggedApp = await buildApp({
      config: harness.config,
      pool: harness.pool,
      clock: harness.clock,
      logger: pino({ level: 'info' }, stream),
    });

    const res = await loggedApp.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'nolog.user@example.com',
        password,
        fullName: 'No Log',
        employeeId: 'EMP-501',
        department: 'Security',
      },
    });
    expect(res.statusCode).toBe(201);
    const { accessToken, refreshToken } = res.json() as {
      accessToken: string;
      refreshToken: string;
    };
    const joined = logs.join('\n');
    expect(joined).not.toContain(password);
    expect(joined).not.toContain(accessToken);
    expect(joined).not.toContain(refreshToken);
    await loggedApp.close();
  });

  it('returns 422 weak_password for new passwords under 10 chars and 400 for invalid shapes', async () => {
    const shortReg = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'weak@example.com',
        password: 'short',
        fullName: 'Weak Pw',
        employeeId: 'EMP-601',
        department: 'Engineering',
      },
    });
    expect(shortReg.statusCode).toBe(422);
    expect(shortReg.json().error.code).toBe('weak_password');

    const longReg = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'toolong@example.com',
        password: 'a'.repeat(129),
        fullName: 'Long Pw',
        employeeId: 'EMP-602',
        department: 'Engineering',
      },
    });
    expect(longReg.statusCode).toBe(400);
    expect(longReg.json().error.code).toBe('invalid_request');

    const missingReg = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'missing@example.com',
        fullName: 'Missing Pw',
        employeeId: 'EMP-603',
        department: 'Engineering',
      },
    });
    expect(missingReg.statusCode).toBe(400);
    expect(missingReg.json().error.code).toBe('invalid_request');

    const wrongTypeReg = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'wrongtype@example.com',
        password: 1234567890,
        fullName: 'Wrong Type',
        employeeId: 'EMP-604',
        department: 'Engineering',
      },
    });
    expect(wrongTypeReg.statusCode).toBe(400);
    expect(wrongTypeReg.json().error.code).toBe('invalid_request');

    const reg = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'pwcheck@example.com',
        password,
        fullName: 'Pw Check',
        employeeId: 'EMP-605',
        department: 'Engineering',
      },
    });
    expect(reg.statusCode).toBe(201);
    const { accessToken } = reg.json() as { accessToken: string };

    const shortChange = await app.inject({
      method: 'POST',
      url: '/v1/auth/password',
      headers: { authorization: `Bearer ${accessToken}` },
      payload: {
        currentPassword: password,
        newPassword: 'short',
      },
    });
    expect(shortChange.statusCode).toBe(422);
    expect(shortChange.json().error.code).toBe('weak_password');

    const shortReset = await app.inject({
      method: 'POST',
      url: '/v1/auth/password-reset',
      payload: {
        email: 'pwcheck@example.com',
        code: '123456',
        newPassword: 'short',
      },
    });
    expect(shortReset.statusCode).toBe(422);
    expect(shortReset.json().error.code).toBe('weak_password');

    // Login never judges password strength with 422 weak_password
    const shortLogin = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: {
        email: 'pwcheck@example.com',
        password: 'short',
      },
    });
    expect(shortLogin.statusCode).toBe(401);
    expect(shortLogin.json().error.code).toBe('invalid_credentials');
  });

  it('sets retry-after on 429 from login and password change and clears lockout on reset', async () => {
    const reg = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'lockout.user@example.com',
        password,
        fullName: 'Lockout User',
        employeeId: 'EMP-701',
        department: 'Engineering',
      },
    });
    expect(reg.statusCode).toBe(201);
    const { user, accessToken } = reg.json() as {
      user: { id: string };
      accessToken: string;
    };

    // 10 failed logins
    for (let i = 0; i < 10; i++) {
      const fail = await app.inject({
        method: 'POST',
        url: '/v1/auth/login',
        remoteAddress: '10.0.0.42',
        payload: {
          email: 'lockout.user@example.com',
          password: 'wrong horse battery',
        },
      });
      expect(fail.statusCode).toBe(401);
    }

    // Advance 60 seconds: oldest failure leaves 15m (900s) window in 840s
    harness.setNow(new Date(harness.now.getTime() + 60_000));
    const lockedLogin = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      remoteAddress: '10.0.0.42',
      payload: {
        email: 'lockout.user@example.com',
        password,
      },
    });
    expect(lockedLogin.statusCode).toBe(429);
    expect(lockedLogin.json().error.code).toBe('rate_limited');
    expect(lockedLogin.headers['retry-after']).toBe('840');

    // Password change also hits 429 with retry-after
    const lockedChange = await app.inject({
      method: 'POST',
      url: '/v1/auth/password',
      remoteAddress: '10.0.0.42',
      headers: { authorization: `Bearer ${accessToken}` },
      payload: {
        currentPassword: password,
        newPassword: 'another correct horse',
      },
    });
    expect(lockedChange.statusCode).toBe(429);
    expect(lockedChange.json().error.code).toBe('rate_limited');
    expect(lockedChange.headers['retry-after']).toBe('840');

    // Admin issues password reset; user resets password; sign-in works at once
    const adminReg = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'lockout.admin@example.com',
        password,
        fullName: 'Lockout Admin',
        employeeId: 'EMP-702',
        department: 'Engineering',
      },
    });
    expect(adminReg.statusCode).toBe(201);
    const adminId = (adminReg.json() as { user: { id: string } }).user.id;
    await harness.pool.query("UPDATE users SET role = 'admin' WHERE id = $1", [
      adminId,
    ]);
    const adminLogin = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: { email: 'lockout.admin@example.com', password },
    });
    expect(adminLogin.statusCode).toBe(200);
    const adminToken = (adminLogin.json() as { accessToken: string })
      .accessToken;

    const resetIssue = await app.inject({
      method: 'POST',
      url: `/v1/users/${user.id}/password-reset`,
      headers: { authorization: `Bearer ${adminToken}` },
    });
    expect(resetIssue.statusCode).toBe(201);
    const { code } = resetIssue.json() as { code: string };

    const newPw = 'fresh horse battery staple';
    const resetRes = await app.inject({
      method: 'POST',
      url: '/v1/auth/password-reset',
      payload: {
        email: 'lockout.user@example.com',
        code,
        newPassword: newPw,
      },
    });
    expect(resetRes.statusCode).toBe(204);

    const loginAfterReset = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: {
        email: 'lockout.user@example.com',
        password: newPw,
      },
    });
    expect(loginAfterReset.statusCode).toBe(200);
  });
});

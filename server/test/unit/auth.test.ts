import { randomBytes } from 'node:crypto';
import { SignJWT } from 'jose';
import type { Pool } from 'pg';
import { describe, expect, it } from 'vitest';
import { signAccessToken, verifyAccessToken } from '../../src/auth/jwt.js';
import {
  getDummyPasswordHash,
  hashPassword,
  verifyPassword,
} from '../../src/auth/password.js';
import { AuthService } from '../../src/auth/service.js';
import type { Config } from '../../src/config.js';
import { ApiError } from '../../src/errors.js';

describe('password hashing', () => {
  it('hashes and verifies a password with self-describing scrypt format', async () => {
    const pw = 'correct horse battery';
    const hash = await hashPassword(pw);
    expect(hash).toMatch(/^scrypt\$N=32768,r=8,p=1\$/);
    expect(await verifyPassword(pw, hash)).toBe(true);
    expect(await verifyPassword('wrong horse battery', hash)).toBe(false);
  });

  it('provides a valid dummy hash for timing equalization', async () => {
    const dummy = await getDummyPasswordHash();
    expect(dummy).toMatch(/^scrypt\$N=32768,r=8,p=1\$/);
    expect(await verifyPassword('any-password', dummy)).toBe(false);
  });
});

describe('JWT access tokens', () => {
  const secret = randomBytes(32).toString('hex');
  const baseTime = new Date('2026-01-15T10:00:00.000Z');

  it('signs and verifies a valid token', async () => {
    const { token } = await signAccessToken('user-123', secret, () => baseTime);
    const sub = await verifyAccessToken(token, secret, () => baseTime);
    expect(sub).toBe('user-123');
  });

  it('rejects an expired token with token_expired', async () => {
    const { token } = await signAccessToken('user-123', secret, () => baseTime);
    const expiredTime = new Date(baseTime.getTime() + 16 * 60 * 1000);
    await expect(
      verifyAccessToken(token, secret, () => expiredTime),
    ).rejects.toMatchObject({
      status: 401,
      code: 'token_expired',
    });
  });

  it('rejects a token signed with a different key', async () => {
    const { token } = await signAccessToken('user-123', secret, () => baseTime);
    const otherSecret = randomBytes(32).toString('hex');
    await expect(
      verifyAccessToken(token, otherSecret, () => baseTime),
    ).rejects.toMatchObject({
      status: 401,
      code: 'unauthenticated',
    });
  });

  it('rejects a token with wrong audience', async () => {
    const token = await new SignJWT({})
      .setProtectedHeader({ alg: 'HS256' })
      .setSubject('user-123')
      .setIssuer('mrbs')
      .setAudience('wrong-aud')
      .setIssuedAt(Math.floor(baseTime.getTime() / 1000))
      .setExpirationTime(Math.floor(baseTime.getTime() / 1000) + 900)
      .sign(new TextEncoder().encode(secret));

    await expect(
      verifyAccessToken(token, secret, () => baseTime),
    ).rejects.toMatchObject({
      status: 401,
      code: 'unauthenticated',
    });
  });

  it('rejects alg: none tokens', async () => {
    const header = Buffer.from(
      JSON.stringify({ alg: 'none', typ: 'JWT' }),
    ).toString('base64url');
    const payload = Buffer.from(
      JSON.stringify({
        sub: 'user-123',
        iss: 'mrbs',
        aud: 'mrbs-app',
        iat: Math.floor(baseTime.getTime() / 1000),
        exp: Math.floor(baseTime.getTime() / 1000) + 900,
      }),
    ).toString('base64url');
    const unsignedToken = `${header}.${payload}.`;

    await expect(
      verifyAccessToken(unsignedToken, secret, () => baseTime),
    ).rejects.toBeInstanceOf(ApiError);
  });
});

describe('resetPassword timing equalization', () => {
  it('hashes the new password even when the email is unknown', async () => {
    let hashCalls = 0;
    const fakePool = {
      query: async () => ({ rows: [], rowCount: 0 }),
    } as unknown as Pool;
    const fakeConfig = {
      jwtSecret: randomBytes(32).toString('hex'),
    } as Config;

    const service = new AuthService(
      fakePool,
      fakeConfig,
      () => new Date('2026-01-15T10:00:00.000Z'),
      async (pw: string) => {
        hashCalls += 1;
        return `fake-hash:${pw.length}`;
      },
    );

    await expect(
      service.resetPassword({
        email: 'nobody@example.test',
        code: 'reset-code-123',
        newPassword: 'correct horse battery',
      }),
    ).rejects.toMatchObject({
      status: 401,
      code: 'invalid_reset_code',
    });

    expect(hashCalls).toBe(1);
  });
});

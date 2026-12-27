import { randomBytes } from 'node:crypto';
import type { Pool } from 'pg';
import { Type } from 'typebox';
import { describe, expect, it } from 'vitest';
import { buildApp } from '../../src/app.js';
import type { Config } from '../../src/config.js';
import { ApiError } from '../../src/errors.js';

const testConfig: Config = {
  databaseUrl: 'postgres://postgres:postgres@127.0.0.1:5432/mrbs',
  jwtSecret: randomBytes(32).toString('hex'),
  port: 0,
  host: '127.0.0.1',
  logLevel: 'silent',
  dbPoolMax: 5,
  trustProxyHops: 0,
  shutdownTimeoutMs: 5000,
  rateLimitPerMinute: 100,
  migrateOnStart: false,
  jobsEnabled: false,
};

const dummyPool = {} as Pool;

describe('buildApp error handling and validation', () => {
  it('returns 404 not_found in contract shape with x-request-id', async () => {
    const app = await buildApp({
      config: testConfig,
      pool: dummyPool,
      clock: () => new Date('2026-01-01T00:00:00.000Z'),
      logger: false,
    });

    const res = await app.inject({ method: 'GET', url: '/does-not-exist' });
    expect(res.statusCode).toBe(404);
    expect(res.headers['x-request-id']).toBeTruthy();
    expect(res.headers['cache-control']).toBe('no-store');
    expect(res.headers['x-content-type-options']).toBe('nosniff');
    expect(res.json()).toEqual({
      error: {
        code: 'not_found',
        message: 'Route not found',
        requestId: res.headers['x-request-id'],
      },
    });
    await app.close();
  });

  it('never leaks thrown error text to the client', async () => {
    const app = await buildApp({
      config: testConfig,
      pool: dummyPool,
      clock: () => new Date('2026-01-01T00:00:00.000Z'),
      logger: false,
    });

    app.get('/boom', async () => {
      throw new Error('sensitive-db-password-in-error');
    });

    const res = await app.inject({ method: 'GET', url: '/boom' });
    expect(res.statusCode).toBe(500);
    const body = res.json();
    expect(body.error.code).toBe('internal');
    expect(body.error.message).toBe('Internal server error');
    expect(JSON.stringify(body)).not.toContain(
      'sensitive-db-password-in-error',
    );
    await app.close();
  });

  it('formats ApiError in contract shape', async () => {
    const app = await buildApp({
      config: testConfig,
      pool: dummyPool,
      clock: () => new Date('2026-01-01T00:00:00.000Z'),
      logger: false,
    });

    app.get('/conflict', async () => {
      throw new ApiError(409, 'room_taken', 'Room is already booked');
    });

    const res = await app.inject({ method: 'GET', url: '/conflict' });
    expect(res.statusCode).toBe(409);
    expect(res.json()).toEqual({
      error: {
        code: 'room_taken',
        message: 'Room is already booked',
        requestId: res.headers['x-request-id'],
      },
    });
    await app.close();
  });

  it('refuses unknown body fields and refuses string "5" for a number in body', async () => {
    const app = await buildApp({
      config: testConfig,
      pool: dummyPool,
      clock: () => new Date('2026-01-01T00:00:00.000Z'),
      logger: false,
    });

    app.post(
      '/echo',
      {
        schema: {
          body: Type.Object(
            { count: Type.Number() },
            { additionalProperties: false },
          ),
        },
      },
      async (req) => req.body,
    );

    const unknownRes = await app.inject({
      method: 'POST',
      url: '/echo',
      payload: { count: 5, extra: true },
    });
    expect(unknownRes.statusCode).toBe(400);
    expect(unknownRes.json().error.code).toBe('invalid_request');

    const coercedRes = await app.inject({
      method: 'POST',
      url: '/echo',
      payload: { count: '5' },
    });
    expect(coercedRes.statusCode).toBe(400);
    expect(coercedRes.json().error.code).toBe('invalid_request');

    await app.close();
  });

  it('coerces numbers in query strings', async () => {
    const app = await buildApp({
      config: testConfig,
      pool: dummyPool,
      clock: () => new Date('2026-01-01T00:00:00.000Z'),
      logger: false,
    });

    app.get(
      '/items',
      {
        schema: {
          querystring: Type.Object({ limit: Type.Number() }),
        },
      },
      async (req) => req.query,
    );

    const res = await app.inject({
      method: 'GET',
      url: '/items?limit=10',
    });
    expect(res.statusCode).toBe(200);
    expect(res.json()).toEqual({ limit: 10 });

    await app.close();
  });

  it('ignores X-Forwarded-For with 0 hops and uses last entry with 1 hop', async () => {
    const app0 = await buildApp({
      config: { ...testConfig, trustProxyHops: 0 },
      pool: dummyPool,
      clock: () => new Date('2026-01-01T00:00:00.000Z'),
      logger: false,
    });
    app0.get('/ip', async (req) => ({ ip: req.ip }));

    const res0 = await app0.inject({
      method: 'GET',
      url: '/ip',
      headers: { 'x-forwarded-for': '203.0.113.1, 198.51.100.2' },
    });
    expect(res0.statusCode).toBe(200);
    expect(res0.json().ip).toBe('127.0.0.1');
    await app0.close();

    const app1 = await buildApp({
      config: { ...testConfig, trustProxyHops: 1 },
      pool: dummyPool,
      clock: () => new Date('2026-01-01T00:00:00.000Z'),
      logger: false,
    });
    app1.get('/ip', async (req) => ({ ip: req.ip }));

    const res1 = await app1.inject({
      method: 'GET',
      url: '/ip',
      headers: { 'x-forwarded-for': '203.0.113.1, 198.51.100.2' },
    });
    expect(res1.statusCode).toBe(200);
    expect(res1.json().ip).toBe('198.51.100.2');
    await app1.close();
  });

  it('returns 400 invalid_request for a malformed UUID in path params', async () => {
    const app = await buildApp({
      config: testConfig,
      pool: dummyPool,
      clock: () => new Date('2026-01-01T00:00:00.000Z'),
      logger: false,
    });

    app.get(
      '/items/:id',
      {
        schema: {
          params: Type.Object({ id: Type.String({ format: 'uuid' }) }),
        },
      },
      async () => ({ ok: true }),
    );

    const res = await app.inject({ method: 'GET', url: '/items/not-a-uuid' });
    expect(res.statusCode).toBe(400);
    expect(res.json().error.code).toBe('invalid_request');
    await app.close();
  });

  it('fails at startup if a /v1 route declares neither public nor an auth guard', async () => {
    const app = await buildApp({
      config: testConfig,
      pool: dummyPool,
      clock: () => new Date('2026-01-01T00:00:00.000Z'),
      logger: false,
    });

    expect(() => {
      app.get('/v1/unguarded', async () => ({ ok: true }));
    }).toThrow(/must declare public or an auth guard/);
    await app.close();
  });
});

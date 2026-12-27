import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { createTestHarness, type TestHarness } from './harness.js';

describe('health endpoints', () => {
  let harness: TestHarness;

  beforeAll(async () => {
    harness = await createTestHarness();
  });

  afterAll(async () => {
    await harness.close();
  });

  it('returns 200 on /healthz and /readyz when ready, and 503 on /readyz when pool is closed', async () => {
    const app = await harness.buildTestApp();

    const healthRes = await app.inject({ method: 'GET', url: '/healthz' });
    expect(healthRes.statusCode).toBe(200);
    expect(healthRes.json()).toEqual({ status: 'ok' });

    const readyRes = await app.inject({ method: 'GET', url: '/readyz' });
    expect(readyRes.statusCode).toBe(200);
    expect(readyRes.json()).toEqual({ status: 'ok' });

    await app.close();
    await harness.pool.end();

    const appAfterClose = await harness.buildTestApp();
    const notReadyRes = await appAfterClose.inject({
      method: 'GET',
      url: '/readyz',
    });
    expect(notReadyRes.statusCode).toBe(503);
    expect(notReadyRes.json().error.code).toBe('unavailable');
    await appAfterClose.close();
  });
});

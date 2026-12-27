import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { migrate } from '../../src/db/migrate.js';
import { createTestHarness, type TestHarness } from './harness.js';

describe('migrations', () => {
  let harness: TestHarness;

  beforeAll(async () => {
    harness = await createTestHarness();
  });

  afterAll(async () => {
    await harness.close();
  });

  it('is idempotent when applied twice', async () => {
    const applied = await migrate(harness.pool);
    expect(applied).toEqual([]);
  });

  it('handles two runners at once under advisory lock', async () => {
    const [a, b] = await Promise.all([
      migrate(harness.pool),
      migrate(harness.pool),
    ]);
    expect(a).toEqual([]);
    expect(b).toEqual([]);
  });

  it('refuses a modified applied migration file', async () => {
    const dir = await mkdtemp(path.join(tmpdir(), 'mrbs-mig-'));
    try {
      await writeFile(
        path.join(dir, '001_initial.sql'),
        '-- modified migration file\n',
        'utf8',
      );
      await expect(migrate(harness.pool, dir)).rejects.toThrow(
        /checksum mismatch/,
      );
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
  });
});

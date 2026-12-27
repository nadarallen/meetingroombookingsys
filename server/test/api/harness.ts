import { randomBytes, randomUUID } from 'node:crypto';
import type { FastifyInstance } from 'fastify';
import { Pool } from 'pg';
import { buildApp } from '../../src/app.js';
import type { Clock } from '../../src/clock.js';
import type { Config } from '../../src/config.js';
import { migrate } from '../../src/db/migrate.js';
import { createPool } from '../../src/db/pool.js';

export interface TestHarness {
  pool: Pool;
  database: string;
  config: Config;
  now: Date;
  clock: Clock;
  setNow: (date: Date) => void;
  buildTestApp: () => Promise<FastifyInstance>;
  close: () => Promise<void>;
}

export async function createTestHarness(): Promise<TestHarness> {
  const baseUrl = process.env.TEST_DATABASE_URL;
  if (!baseUrl) {
    throw new Error(
      'TEST_DATABASE_URL is required to run API tests (must not be skipped)',
    );
  }

  const database = `mrbs_test_${randomUUID().replace(/-/g, '')}`;
  const adminPool = new Pool({ connectionString: baseUrl, max: 2 });
  await adminPool.query(`CREATE DATABASE "${database}"`);

  const dbUrl = new URL(baseUrl);
  dbUrl.pathname = `/${database}`;

  let currentNow = new Date('2026-01-15T10:00:00.000Z');
  const clock: Clock = () => currentNow;

  const config: Config = {
    databaseUrl: dbUrl.toString(),
    jwtSecret: randomBytes(32).toString('hex'),
    port: 0,
    host: '127.0.0.1',
    logLevel: 'silent',
    dbPoolMax: 5,
    trustProxyHops: 0,
    shutdownTimeoutMs: 5000,
    rateLimitPerMinute: 1000,
    migrateOnStart: false,
    jobsEnabled: false,
  };

  const pool = createPool(config);
  await migrate(pool);

  return {
    pool,
    database,
    config,
    get now() {
      return currentNow;
    },
    clock,
    setNow(date: Date) {
      currentNow = date;
    },
    async buildTestApp() {
      return buildApp({ config, pool, clock, logger: false });
    },
    async close() {
      if (!pool.ended) {
        await pool.end();
      }
      await adminPool.query(
        `DROP DATABASE IF EXISTS "${database}" WITH (FORCE)`,
      );
      await adminPool.end();
    },
  };
}

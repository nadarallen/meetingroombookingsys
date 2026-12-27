import { randomBytes } from 'node:crypto';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../../src/config.js';
import { resolvePackageRoot } from '../../src/db/migrate.js';

describe('loadConfig', () => {
  it('lists every missing or invalid variable name in one message without values', () => {
    const secretVal = 'super-secret-value-that-must-not-leak';
    const env: NodeJS.ProcessEnv = {
      DATABASE_URL: '',
      JWT_SECRET: 'short',
      PORT: '99999',
      LOG_LEVEL: 'verbose',
      DB_POOL_MAX: '0',
      TRUST_PROXY_HOPS: '-1',
      SHUTDOWN_TIMEOUT_MS: 'abc',
      RATE_LIMIT_PER_MINUTE: '0',
      MIGRATE_ON_START: 'yes',
    };

    let message = '';
    try {
      loadConfig({ ...env, EXTRA_SECRET: secretVal });
    } catch (err) {
      message = (err as Error).message;
    }

    expect(message).toContain('DATABASE_URL');
    expect(message).toContain('JWT_SECRET');
    expect(message).toContain('PORT');
    expect(message).toContain('LOG_LEVEL');
    expect(message).toContain('DB_POOL_MAX');
    expect(message).toContain('TRUST_PROXY_HOPS');
    expect(message).toContain('SHUTDOWN_TIMEOUT_MS');
    expect(message).toContain('RATE_LIMIT_PER_MINUTE');
    expect(message).toContain('MIGRATE_ON_START');
    expect(message).not.toContain('short');
    expect(message).not.toContain('99999');
    expect(message).not.toContain('verbose');
    expect(message).not.toContain(secretVal);
  });

  it('refuses the .env.example secret', () => {
    const envExamplePath = path.join(resolvePackageRoot(), '.env.example');
    const raw = readFileSync(envExamplePath, 'utf8');
    const env: NodeJS.ProcessEnv = {};
    for (const line of raw.split('\n')) {
      const trimmed = line.trim();
      if (!trimmed || trimmed.startsWith('#')) continue;
      const eq = trimmed.indexOf('=');
      if (eq !== -1) {
        env[trimmed.slice(0, eq)] = trimmed.slice(eq + 1);
      }
    }

    expect(() => loadConfig(env)).toThrow(/JWT_SECRET/);
  });

  it('accepts valid configuration with defaults', () => {
    const cfg = loadConfig({
      DATABASE_URL: 'postgres://postgres:postgres@127.0.0.1:5432/mrbs',
      JWT_SECRET: randomBytes(32).toString('hex'),
    });

    expect(cfg.port).toBe(8080);
    expect(cfg.host).toBe('127.0.0.1');
    expect(cfg.logLevel).toBe('info');
    expect(cfg.dbPoolMax).toBe(10);
    expect(cfg.trustProxyHops).toBe(0);
    expect(cfg.shutdownTimeoutMs).toBe(10000);
    expect(cfg.rateLimitPerMinute).toBe(300);
    expect(cfg.migrateOnStart).toBe(false);
  });
});

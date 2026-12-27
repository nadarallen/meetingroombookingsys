import { createHash } from 'node:crypto';
import { existsSync } from 'node:fs';
import { readdir, readFile } from 'node:fs/promises';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import type { Pool } from 'pg';
import { loadConfig } from '../config.js';
import { createPool } from './pool.js';

const MIGRATION_LOCK_KEY = 61726273; // 'mrbs'
const MIGRATION_FILE_RE = /^\d{3}_[A-Za-z0-9_]+\.sql$/;

export function resolvePackageRoot(): string {
  let dir = import.meta.dirname;
  while (true) {
    if (existsSync(path.join(dir, 'package.json'))) {
      return dir;
    }
    const parent = path.dirname(dir);
    if (parent === dir) {
      throw new Error('Could not locate server package.json');
    }
    dir = parent;
  }
}

export function defaultMigrationsDir(): string {
  return path.join(resolvePackageRoot(), 'migrations');
}

export interface MigrationFile {
  name: string;
  sha256: string;
  sql: string;
}

export async function loadMigrationFiles(
  dir: string = defaultMigrationsDir(),
): Promise<MigrationFile[]> {
  const entries = await readdir(dir);
  const names = entries.filter((name) => MIGRATION_FILE_RE.test(name)).sort();
  const files: MigrationFile[] = [];
  for (const name of names) {
    const sql = await readFile(path.join(dir, name), 'utf8');
    const sha256 = createHash('sha256').update(sql, 'utf8').digest('hex');
    files.push({ name, sha256, sql });
  }
  return files;
}

export async function migrate(
  pool: Pool,
  migrationsDir: string = defaultMigrationsDir(),
): Promise<string[]> {
  const files = await loadMigrationFiles(migrationsDir);
  const fileMap = new Map(files.map((f) => [f.name, f]));
  const appliedNow: string[] = [];

  const client = await pool.connect();
  try {
    await client.query('SELECT pg_advisory_lock($1)', [MIGRATION_LOCK_KEY]);
    try {
      await client.query(`
        CREATE TABLE IF NOT EXISTS schema_migrations (
          name text PRIMARY KEY,
          sha256 text NOT NULL,
          applied_at timestamptz NOT NULL DEFAULT now()
        )
      `);

      const existing = await client.query<{ name: string; sha256: string }>(
        'SELECT name, sha256 FROM schema_migrations ORDER BY name',
      );

      for (const row of existing.rows) {
        const file = fileMap.get(row.name);
        if (!file) {
          throw new Error(
            `Applied migration ${row.name} is missing from ${migrationsDir}`,
          );
        }
        if (file.sha256 !== row.sha256) {
          throw new Error(
            `Applied migration ${row.name} has been modified (checksum mismatch)`,
          );
        }
      }

      const appliedSet = new Set(existing.rows.map((r) => r.name));
      for (const file of files) {
        if (appliedSet.has(file.name)) {
          continue;
        }
        await client.query('BEGIN');
        try {
          await client.query(file.sql);
          await client.query(
            'INSERT INTO schema_migrations (name, sha256) VALUES ($1, $2)',
            [file.name, file.sha256],
          );
          await client.query('COMMIT');
          appliedNow.push(file.name);
        } catch (err) {
          try {
            await client.query('ROLLBACK');
          } catch {
            // Ignore rollback failure so the original error surfaces.
          }
          throw err;
        }
      }
    } finally {
      await client.query('SELECT pg_advisory_unlock($1)', [MIGRATION_LOCK_KEY]);
    }
  } finally {
    client.release();
  }

  return appliedNow;
}

export async function areMigrationsCurrent(
  pool: Pool,
  expectedMigrations?: readonly Pick<MigrationFile, 'name' | 'sha256'>[],
  migrationsDir: string = defaultMigrationsDir(),
): Promise<boolean> {
  const files = expectedMigrations ?? (await loadMigrationFiles(migrationsDir));
  const res = await pool.query<{ name: string; sha256: string }>(
    'SELECT name, sha256 FROM schema_migrations',
  );
  const applied = new Map(res.rows.map((r) => [r.name, r.sha256]));
  for (const file of files) {
    if (applied.get(file.name) !== file.sha256) {
      return false;
    }
  }
  return true;
}

const isMain =
  process.argv[1] !== undefined &&
  import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href;

if (isMain) {
  const config = loadConfig();
  const pool = createPool(config);
  migrate(pool)
    .then((applied) => {
      console.log(
        applied.length === 0
          ? 'Migrations up to date'
          : `Applied migrations: ${applied.join(', ')}`,
      );
    })
    .finally(() => pool.end());
}

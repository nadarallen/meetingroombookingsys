import { Pool, type PoolClient } from 'pg';
import type { Config } from '../config.js';

export function createPool(config: Config): Pool {
  const pool = new Pool({
    connectionString: config.databaseUrl,
    max: config.dbPoolMax,
    connectionTimeoutMillis: 5000,
    idleTimeoutMillis: 30000,
    statement_timeout: 10000,
  });
  // Idle client errors are emitted on the pool; without a listener Node exits.
  pool.on('error', (err) => {
    console.error('Unexpected database pool error:', err.message);
  });
  return pool;
}

export async function withTransaction<T>(
  pool: Pool,
  fn: (client: PoolClient) => Promise<T>,
): Promise<T> {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    const result = await fn(client);
    await client.query('COMMIT');
    return result;
  } catch (err) {
    try {
      await client.query('ROLLBACK');
    } catch {
      // Ignore rollback errors so the original error surfaces.
    }
    throw err;
  } finally {
    client.release();
  }
}

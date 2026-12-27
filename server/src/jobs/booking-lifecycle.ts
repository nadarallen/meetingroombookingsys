import type { FastifyBaseLogger } from 'fastify';
import type { Pool, PoolClient } from 'pg';
import type { Clock } from '../clock.js';
import { withTransaction } from '../db/pool.js';

const ADVISORY_LOCK_KEY = 7429104821;
const BATCH_SIZE = 500;
const INTERVAL_MS = 60_000;
const MAX_JITTER_MS = 5_000;
const ONE_DAY_MS = 86_400_000;

export interface LifecycleRunResult {
  acquired: boolean;
  transitioned: number;
  deletedTokens: number;
  deletedResetCodes: number;
  deletedLoginFailures: number;
}

async function deleteExpiredBatch(
  client: PoolClient,
  sql: string,
  cutoff: Date,
): Promise<number> {
  let total = 0;
  while (true) {
    const res = await client.query(sql, [cutoff, BATCH_SIZE]);
    const count = res.rowCount ?? 0;
    total += count;
    if (count < BATCH_SIZE) {
      break;
    }
  }
  return total;
}

/**
 * Run one pass of the booking lifecycle and auth cleanup job inside a single
 * transaction guarded by a PostgreSQL advisory lock.
 */
export async function runBookingLifecycleOnce(
  pool: Pool,
  clock: Clock,
): Promise<LifecycleRunResult> {
  const now = clock();
  return withTransaction(pool, async (client) => {
    const lockRes = await client.query<{ acquired: boolean }>(
      'SELECT pg_try_advisory_xact_lock($1) AS acquired',
      [ADVISORY_LOCK_KEY],
    );
    if (!lockRes.rows[0]?.acquired) {
      return {
        acquired: false,
        transitioned: 0,
        deletedTokens: 0,
        deletedResetCodes: 0,
        deletedLoginFailures: 0,
      };
    }

    const settingsRes = await client.query<{
      confirmation_mode: string;
      check_in_window_minutes: number;
    }>(
      'SELECT confirmation_mode, check_in_window_minutes FROM settings WHERE id = 1',
    );
    const settings = settingsRes.rows[0];
    if (!settings) {
      throw new Error('Site settings row is missing');
    }

    let transitioned = 0;
    while (true) {
      const res = await client.query(
        `WITH target AS (
					SELECT b.id
					FROM bookings b
					WHERE (
						(b.status = 'pending' AND b.start_at <= $1)
						OR (
							b.status = 'confirmed'
							AND (
								(
									$2 = 'auto_confirm_checkin'
									AND b.checked_in = false
									AND LEAST(b.start_at + make_interval(mins => $3), b.end_at) <= $1
								)
								OR (
									b.end_at <= $1
									AND ($2 <> 'auto_confirm_checkin' OR b.checked_in = true)
								)
							)
						)
					)
					ORDER BY b.id
					LIMIT $4
					FOR UPDATE SKIP LOCKED
				)
				UPDATE bookings b
				SET
					status = CASE
						WHEN b.status = 'pending' THEN 'rejected'
						WHEN $2 = 'auto_confirm_checkin'
							AND b.checked_in = false
							AND LEAST(b.start_at + make_interval(mins => $3), b.end_at) <= $1
						THEN 'noShow'
						ELSE 'completed'
					END,
					updated_at = $1
				FROM target
				WHERE b.id = target.id`,
        [
          now,
          settings.confirmation_mode,
          settings.check_in_window_minutes,
          BATCH_SIZE,
        ],
      );
      const count = res.rowCount ?? 0;
      transitioned += count;
      if (count < BATCH_SIZE) {
        break;
      }
    }

    const deletedTokens = await deleteExpiredBatch(
      client,
      `DELETE FROM refresh_tokens
			 WHERE token_hash IN (
				SELECT token_hash FROM refresh_tokens WHERE expires_at <= $1 LIMIT $2
			 )`,
      now,
    );

    const deletedResetCodes = await deleteExpiredBatch(
      client,
      `DELETE FROM password_reset_codes
			 WHERE user_id IN (
				SELECT user_id FROM password_reset_codes WHERE expires_at <= $1 LIMIT $2
			 )`,
      now,
    );

    const failureCutoff = new Date(now.getTime() - ONE_DAY_MS);
    const deletedLoginFailures = await deleteExpiredBatch(
      client,
      `DELETE FROM login_failures
			 WHERE ctid IN (
				SELECT ctid FROM login_failures WHERE failed_at <= $1 LIMIT $2
			 )`,
      failureCutoff,
    );

    return {
      acquired: true,
      transitioned,
      deletedTokens,
      deletedResetCodes,
      deletedLoginFailures,
    };
  });
}

export interface LifecycleJobHandle {
  stop: () => Promise<void>;
}

/**
 * Start the once-a-minute booking lifecycle job with a small random initial
 * delay. Never runs two passes at once in the same process.
 */
export function startBookingLifecycleJob(
  pool: Pool,
  clock: Clock,
  log: FastifyBaseLogger,
): LifecycleJobHandle {
  let stopped = false;
  let inFlight: Promise<void> | null = null;
  let initialTimer: ReturnType<typeof setTimeout> | null = null;
  let intervalTimer: ReturnType<typeof setInterval> | null = null;

  const tick = (): void => {
    if (stopped || inFlight !== null) {
      return;
    }
    inFlight = runBookingLifecycleOnce(pool, clock)
      .then((res) => {
        if (res.acquired && res.transitioned > 0) {
          log.info(
            { transitioned: res.transitioned },
            'Booking lifecycle transitions applied',
          );
        }
      })
      .catch((err) => {
        log.error({ err }, 'Booking lifecycle job failed');
      })
      .finally(() => {
        inFlight = null;
      });
  };

  const jitterMs = Math.floor(Math.random() * MAX_JITTER_MS);
  initialTimer = setTimeout(() => {
    initialTimer = null;
    if (stopped) {
      return;
    }
    tick();
    intervalTimer = setInterval(tick, INTERVAL_MS);
    intervalTimer.unref();
  }, jitterMs);
  initialTimer.unref();

  return {
    stop: async () => {
      stopped = true;
      if (initialTimer !== null) {
        clearTimeout(initialTimer);
        initialTimer = null;
      }
      if (intervalTimer !== null) {
        clearInterval(intervalTimer);
        intervalTimer = null;
      }
      if (inFlight !== null) {
        await inFlight;
      }
    },
  };
}

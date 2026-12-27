import type { Pool, PoolClient, QueryResultRow } from 'pg';
import type { AuthUser } from '../auth/guard.js';
import { ApiError } from '../errors.js';
import type { Cursor } from '../pagination.js';

export type BookingStatus =
  'pending' | 'confirmed' | 'rejected' | 'cancelled' | 'completed' | 'noShow';

export interface BookingRow {
  id: string;
  roomId: string;
  userId: string;
  startAt: Date;
  startAtText: string;
  endAt: Date;
  heldFrom: Date;
  heldTo: Date;
  status: BookingStatus;
  title: string | null;
  notes: string | null;
  checkedIn: boolean;
  createdAt: Date;
  updatedAt: Date;
}

export interface Booking {
  id: string;
  roomId: string;
  userId: string;
  startTime: string;
  endTime: string;
  status: BookingStatus;
  title: string | null;
  notes: string | null;
  checkedIn: boolean;
  createdAt: string;
  updatedAt: string;
}

export type DbClient = Pool | PoolClient;

const BOOKING_COLUMNS = `
	id,
	room_id,
	user_id,
	start_at,
	start_at::text AS start_at_text,
	end_at,
	held_from,
	held_to,
	status,
	title,
	notes,
	checked_in,
	created_at,
	updated_at
`;

function mapRow(row: QueryResultRow): BookingRow {
  return {
    id: row.id as string,
    roomId: row.room_id as string,
    userId: row.user_id as string,
    startAt: row.start_at as Date,
    startAtText: row.start_at_text as string,
    endAt: row.end_at as Date,
    heldFrom: row.held_from as Date,
    heldTo: row.held_to as Date,
    status: row.status as BookingStatus,
    title: (row.title as string | null) ?? null,
    notes: (row.notes as string | null) ?? null,
    checkedIn: row.checked_in as boolean,
    createdAt: row.created_at as Date,
    updatedAt: row.updated_at as Date,
  };
}

/**
 * Convert a booking row to the API representation for a given viewer.
 * Members never see title or notes of other people's bookings.
 */
export function toBooking(
  row: BookingRow,
  viewer: Pick<AuthUser, 'id' | 'role'>,
): Booking {
  const canSeeDetails = viewer.role === 'admin' || row.userId === viewer.id;
  return {
    id: row.id,
    roomId: row.roomId,
    userId: row.userId,
    startTime: row.startAt.toISOString(),
    endTime: row.endAt.toISOString(),
    status: row.status,
    title: canSeeDetails ? row.title : null,
    notes: canSeeDetails ? row.notes : null,
    checkedIn: row.checkedIn,
    createdAt: row.createdAt.toISOString(),
    updatedAt: row.updatedAt.toISOString(),
  };
}

function isPgError(err: unknown, code: string, constraint?: string): boolean {
  if (typeof err !== 'object' || err === null) {
    return false;
  }
  const pgErr = err as { code?: unknown; constraint?: unknown };
  if (pgErr.code !== code) {
    return false;
  }
  return constraint === undefined || pgErr.constraint === constraint;
}

const MAX_TX_RETRIES = 5;

/**
 * Run a callback inside a PostgreSQL transaction, retrying on deadlock (40P01)
 * or serialization failure (40001).
 */
export async function withBookingTx<T>(
  pool: Pool,
  fn: (client: PoolClient) => Promise<T>,
): Promise<T> {
  for (let attempt = 1; attempt <= MAX_TX_RETRIES; attempt++) {
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      const result = await fn(client);
      await client.query('COMMIT');
      return result;
    } catch (err) {
      await client.query('ROLLBACK').catch(() => {});
      const retryable = isPgError(err, '40P01') || isPgError(err, '40001');
      if (retryable) {
        if (attempt < MAX_TX_RETRIES) {
          const delayMs = 10 + Math.floor(Math.random() * 41);
          await new Promise((resolve) => setTimeout(resolve, delayMs));
          continue;
        }
        throw new ApiError(
          503,
          'unavailable',
          'Service temporarily unavailable, please retry',
        );
      }
      if (isPgError(err, '23P01', 'bookings_no_overlap')) {
        throw new ApiError(
          409,
          'room_taken',
          'Room is already booked for this time',
        );
      }
      throw err;
    } finally {
      client.release();
    }
  }
  throw new Error('Unreachable');
}

export async function lockRoomForNoKeyUpdate(
  client: PoolClient,
  roomId: string,
): Promise<{ id: string; isActive: boolean } | null> {
  const res = await client.query(
    `SELECT id, is_active
		 FROM rooms
		 WHERE id = $1 AND deleted_at IS NULL
		 FOR NO KEY UPDATE`,
    [roomId],
  );
  const row = res.rows[0];
  if (!row) {
    return null;
  }
  return {
    id: row.id as string,
    isActive: row.is_active as boolean,
  };
}

export async function getBookingById(
  db: DbClient,
  id: string,
): Promise<BookingRow | null> {
  const res = await db.query(
    `SELECT ${BOOKING_COLUMNS} FROM bookings WHERE id = $1`,
    [id],
  );
  return res.rows[0] ? mapRow(res.rows[0]) : null;
}

export async function getBookingByIdForUpdate(
  client: PoolClient,
  id: string,
): Promise<BookingRow | null> {
  const res = await client.query(
    `SELECT ${BOOKING_COLUMNS} FROM bookings WHERE id = $1 FOR UPDATE`,
    [id],
  );
  return res.rows[0] ? mapRow(res.rows[0]) : null;
}

export interface InsertBookingParams {
  id: string;
  roomId: string;
  userId: string;
  startAt: Date;
  endAt: Date;
  heldFrom: Date;
  heldTo: Date;
  status: BookingStatus;
  title: string | null;
  notes: string | null;
  now: Date;
}

export async function insertBookingIgnoreConflict(
  client: PoolClient,
  params: InsertBookingParams,
): Promise<BookingRow | null> {
  const res = await client.query(
    `INSERT INTO bookings (
			id, room_id, user_id, start_at, end_at, held_from, held_to,
			status, title, notes, checked_in, created_at, updated_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, false, $11, $11)
		ON CONFLICT (id) DO NOTHING
		RETURNING ${BOOKING_COLUMNS}`,
    [
      params.id,
      params.roomId,
      params.userId,
      params.startAt,
      params.endAt,
      params.heldFrom,
      params.heldTo,
      params.status,
      params.title,
      params.notes,
      params.now,
    ],
  );
  return res.rows[0] ? mapRow(res.rows[0]) : null;
}

export interface UpdateBookingParams {
  id: string;
  roomId: string;
  startAt: Date;
  endAt: Date;
  heldFrom: Date;
  heldTo: Date;
  status: BookingStatus;
  title: string | null;
  notes: string | null;
  checkedIn: boolean;
  now: Date;
}

export async function updateBooking(
  client: PoolClient,
  params: UpdateBookingParams,
): Promise<BookingRow> {
  const res = await client.query(
    `UPDATE bookings
		 SET room_id = $2,
		     start_at = $3,
		     end_at = $4,
		     held_from = $5,
		     held_to = $6,
		     status = $7,
		     title = $8,
		     notes = $9,
		     checked_in = $10,
		     updated_at = $11
		 WHERE id = $1
		 RETURNING ${BOOKING_COLUMNS}`,
    [
      params.id,
      params.roomId,
      params.startAt,
      params.endAt,
      params.heldFrom,
      params.heldTo,
      params.status,
      params.title,
      params.notes,
      params.checkedIn,
      params.now,
    ],
  );
  return mapRow(res.rows[0]);
}

export async function deleteBooking(
  client: PoolClient,
  id: string,
): Promise<void> {
  await client.query('DELETE FROM bookings WHERE id = $1', [id]);
}

export interface ListBookingsFilter {
  from?: Date;
  to?: Date;
  roomId?: string;
  status?: BookingStatus;
  userId?: string;
  cursor?: Cursor;
  limit: number;
}

export async function listBookings(
  db: DbClient,
  filter: ListBookingsFilter,
): Promise<BookingRow[]> {
  const conditions: string[] = [];
  const values: unknown[] = [];

  if (filter.from !== undefined && filter.to !== undefined) {
    values.push(filter.to, filter.from);
    conditions.push(
      `start_at < $${values.length - 1} AND end_at > $${values.length}`,
    );
  }
  if (filter.roomId !== undefined) {
    values.push(filter.roomId);
    conditions.push(`room_id = $${values.length}`);
  }
  if (filter.status !== undefined) {
    values.push(filter.status);
    conditions.push(`status = $${values.length}`);
  }
  if (filter.userId !== undefined) {
    values.push(filter.userId);
    conditions.push(`user_id = $${values.length}`);
  }
  if (filter.cursor !== undefined) {
    values.push(filter.cursor.key, filter.cursor.id);
    conditions.push(
      `(start_at, id) > ($${values.length - 1}::timestamptz, $${values.length}::uuid)`,
    );
  }

  values.push(filter.limit + 1);
  const where =
    conditions.length > 0 ? `WHERE ${conditions.join(' AND ')}` : '';

  const res = await db.query(
    `SELECT ${BOOKING_COLUMNS}
		 FROM bookings
		 ${where}
		 ORDER BY start_at ASC, id ASC
		 LIMIT $${values.length}`,
    values,
  );
  return res.rows.map(mapRow);
}

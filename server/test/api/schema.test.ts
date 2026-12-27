import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { createTestHarness, type TestHarness } from './harness.js';

describe('bookings exclusion constraint', () => {
  let harness: TestHarness;
  const userId = randomUUID();
  const roomA = 'room-a';
  const roomB = 'room-b';

  beforeAll(async () => {
    harness = await createTestHarness();
    await harness.pool.query(
      `INSERT INTO users (id, email, password_hash, full_name, employee_id, department, role)
       VALUES ($1, 'asha@example.com', 'hash', 'Asha Example', 'E001', 'Eng', 'member')`,
      [userId],
    );
    await harness.pool.query(
      `INSERT INTO rooms (id, name, capacity) VALUES ($1, 'Room A', 4), ($2, 'Room B', 6)`,
      [roomA, roomB],
    );
  });

  afterAll(async () => {
    await harness.close();
  });

  it('refuses overlapping live bookings with SQLSTATE 23P01, allows touching, cancelled, and other rooms', async () => {
    const t1 = '2026-02-01T10:00:00.000Z';
    const t2 = '2026-02-01T11:00:00.000Z';
    const t3 = '2026-02-01T12:00:00.000Z';

    await harness.pool.query(
      `INSERT INTO bookings (id, room_id, user_id, start_at, end_at, held_from, held_to, status, title)
       VALUES ($1, $2, $3, $4, $5, $4, $5, 'confirmed', 'First')`,
      [randomUUID(), roomA, userId, t1, t2],
    );

    // Overlapping live booking in same room -> 23P01
    await expect(
      harness.pool.query(
        `INSERT INTO bookings (id, room_id, user_id, start_at, end_at, held_from, held_to, status, title)
         VALUES ($1, $2, $3, '2026-02-01T10:30:00.000Z', '2026-02-01T11:30:00.000Z', '2026-02-01T10:30:00.000Z', '2026-02-01T11:30:00.000Z', 'pending', 'Overlap')`,
        [randomUUID(), roomA, userId],
      ),
    ).rejects.toMatchObject({ code: '23P01' });

    // Touching booking [11:00, 12:00) -> allowed
    await harness.pool.query(
      `INSERT INTO bookings (id, room_id, user_id, start_at, end_at, held_from, held_to, status, title)
       VALUES ($1, $2, $3, $4, $5, $4, $5, 'confirmed', 'Touching')`,
      [randomUUID(), roomA, userId, t2, t3],
    );

    // Cancelled booking overlapping [10:00, 11:00) -> allowed
    await harness.pool.query(
      `INSERT INTO bookings (id, room_id, user_id, start_at, end_at, held_from, held_to, status, title)
       VALUES ($1, $2, $3, $4, $5, $4, $5, 'cancelled', 'Cancelled')`,
      [randomUUID(), roomA, userId, t1, t2],
    );

    // Overlapping booking in another room -> allowed
    await harness.pool.query(
      `INSERT INTO bookings (id, room_id, user_id, start_at, end_at, held_from, held_to, status, title)
       VALUES ($1, $2, $3, $4, $5, $4, $5, 'confirmed', 'Other room')`,
      [randomUUID(), roomB, userId, t1, t2],
    );
  });
});

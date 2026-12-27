import { randomUUID } from 'node:crypto';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { runBookingLifecycleOnce } from '../../src/jobs/booking-lifecycle.js';
import { createTestHarness, type TestHarness } from './harness.js';

describe('booking lifecycle job', () => {
  let h: TestHarness;
  let app: FastifyInstance;

  beforeEach(async () => {
    h = await createTestHarness();
    app = await h.buildTestApp();
  });

  afterEach(async () => {
    await app.close();
    await h.close();
  });

  async function setupUserAndRoom(): Promise<{
    accessToken: string;
    userId: string;
    roomId: string;
  }> {
    const reg = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'asha@example.com',
        password: 'correct horse battery',
        fullName: 'Asha Example',
        employeeId: 'E1',
        department: 'Ops',
      },
    });
    expect(reg.statusCode).toBe(201);
    const body = reg.json() as {
      accessToken: string;
      user: { id: string };
    };

    const roomId = 'room-1';
    await h.pool.query(
      `INSERT INTO rooms (id, name, capacity, location, description, is_active)
			 VALUES ($1, 'Room One', 6, 'Floor 1', 'Test room', true)`,
      [roomId],
    );

    return {
      accessToken: body.accessToken,
      userId: body.user.id,
      roomId,
    };
  }

  async function setMode(
    mode: 'auto_confirm_checkin' | 'approval' | 'auto_confirm_only',
    checkInWindowMinutes = 15,
  ): Promise<void> {
    await h.pool.query(
      `UPDATE settings
			 SET confirmation_mode = $1, check_in_window_minutes = $2
			 WHERE id = 1`,
      [mode, checkInWindowMinutes],
    );
  }

  async function insertBooking(opts: {
    roomId: string;
    userId: string;
    startAt: Date;
    endAt: Date;
    status: 'pending' | 'confirmed';
    checkedIn?: boolean;
  }): Promise<string> {
    const id = randomUUID();
    await h.pool.query(
      `INSERT INTO bookings (
				id, room_id, user_id, start_at, end_at, held_from, held_to, status, checked_in
			) VALUES ($1, $2, $3, $4, $5, $4, $5, $6, $7)`,
      [
        id,
        opts.roomId,
        opts.userId,
        opts.startAt,
        opts.endAt,
        opts.status,
        opts.checkedIn ?? false,
      ],
    );
    return id;
  }

  async function getBookingStatus(
    id: string,
  ): Promise<{ status: string; checkedIn: boolean }> {
    const res = await h.pool.query<{ status: string; checked_in: boolean }>(
      'SELECT status, checked_in FROM bookings WHERE id = $1',
      [id],
    );
    const row = res.rows[0];
    if (!row) {
      throw new Error(`Booking ${id} not found`);
    }
    return { status: row.status, checkedIn: row.checked_in };
  }

  it('transitions pending -> rejected at start_at in all modes', async () => {
    const { userId, roomId } = await setupUserAndRoom();
    for (const mode of [
      'auto_confirm_checkin',
      'approval',
      'auto_confirm_only',
    ] as const) {
      await setMode(mode);
      const startAt = new Date('2026-01-15T11:00:00.000Z');
      const endAt = new Date('2026-01-15T12:00:00.000Z');
      const id = await insertBooking({
        roomId,
        userId,
        startAt,
        endAt,
        status: 'pending',
      });

      // 1 second before start: stays pending
      await runBookingLifecycleOnce(
        h.pool,
        () => new Date(startAt.getTime() - 1000),
      );
      expect((await getBookingStatus(id)).status).toBe('pending');

      // 1 second after start: becomes rejected
      await runBookingLifecycleOnce(
        h.pool,
        () => new Date(startAt.getTime() + 1000),
      );
      expect((await getBookingStatus(id)).status).toBe('rejected');
    }
  });

  it('transitions confirmed -> noShow only in auto_confirm_checkin when unchecked', async () => {
    const { userId, roomId } = await setupUserAndRoom();
    await setMode('auto_confirm_checkin', 15);

    const startAt = new Date('2026-01-15T11:00:00.000Z');
    const endAt = new Date('2026-01-15T12:00:00.000Z');
    const windowEnd = new Date(startAt.getTime() + 15 * 60_000);

    const id = await insertBooking({
      roomId,
      userId,
      startAt,
      endAt,
      status: 'confirmed',
      checkedIn: false,
    });

    await runBookingLifecycleOnce(
      h.pool,
      () => new Date(windowEnd.getTime() - 1000),
    );
    expect((await getBookingStatus(id)).status).toBe('confirmed');

    await runBookingLifecycleOnce(
      h.pool,
      () => new Date(windowEnd.getTime() + 1000),
    );
    expect((await getBookingStatus(id)).status).toBe('noShow');
  });

  it('caps check-in window at booking end_at', async () => {
    const { userId, roomId } = await setupUserAndRoom();
    await setMode('auto_confirm_checkin', 60);

    const startAt = new Date('2026-01-15T11:00:00.000Z');
    const endAt = new Date('2026-01-15T11:30:00.000Z');
    const id = await insertBooking({
      roomId,
      userId,
      startAt,
      endAt,
      status: 'confirmed',
      checkedIn: false,
    });

    await runBookingLifecycleOnce(
      h.pool,
      () => new Date(endAt.getTime() - 1000),
    );
    expect((await getBookingStatus(id)).status).toBe('confirmed');

    await runBookingLifecycleOnce(
      h.pool,
      () => new Date(endAt.getTime() + 1000),
    );
    expect((await getBookingStatus(id)).status).toBe('noShow');
  });

  it('transitions confirmed -> completed at end_at when checked in or in other modes', async () => {
    const { userId, roomId } = await setupUserAndRoom();
    const startAt = new Date('2026-01-15T11:00:00.000Z');
    const endAt = new Date('2026-01-15T12:00:00.000Z');

    // auto_confirm_checkin with checkedIn=true
    await setMode('auto_confirm_checkin', 15);
    const checkedId = await insertBooking({
      roomId,
      userId,
      startAt,
      endAt,
      status: 'confirmed',
      checkedIn: true,
    });
    await runBookingLifecycleOnce(
      h.pool,
      () => new Date(endAt.getTime() - 1000),
    );
    expect((await getBookingStatus(checkedId)).status).toBe('confirmed');
    await runBookingLifecycleOnce(
      h.pool,
      () => new Date(endAt.getTime() + 1000),
    );
    expect((await getBookingStatus(checkedId)).status).toBe('completed');

    // approval and auto_confirm_only with checkedIn=false
    for (const mode of ['approval', 'auto_confirm_only'] as const) {
      await setMode(mode, 15);
      const id = await insertBooking({
        roomId,
        userId,
        startAt,
        endAt,
        status: 'confirmed',
        checkedIn: false,
      });
      await runBookingLifecycleOnce(
        h.pool,
        () => new Date(endAt.getTime() - 1000),
      );
      expect((await getBookingStatus(id)).status).toBe('confirmed');
      await runBookingLifecycleOnce(
        h.pool,
        () => new Date(endAt.getTime() + 1000),
      );
      expect((await getBookingStatus(id)).status).toBe('completed');
    }
  });

  it('frees a noShow slot so it can be booked again', async () => {
    h.setNow(new Date('2026-01-15T10:16:00.000Z'));
    const { accessToken, userId, roomId } = await setupUserAndRoom();
    await setMode('auto_confirm_checkin', 15);

    const startAt = new Date('2026-01-15T10:00:00.000Z');
    const endAt = new Date('2026-01-15T11:00:00.000Z');
    await insertBooking({
      roomId,
      userId,
      startAt,
      endAt,
      status: 'confirmed',
      checkedIn: false,
    });

    await runBookingLifecycleOnce(
      h.pool,
      () => new Date(startAt.getTime() + 16 * 60_000),
    );

    const newBookingId = randomUUID();
    const res = await app.inject({
      method: 'PUT',
      url: `/v1/bookings/${newBookingId}`,
      headers: { authorization: `Bearer ${accessToken}` },
      payload: {
        roomId,
        startTime: '2026-01-15T10:30:00.000Z',
        endTime: '2026-01-15T11:00:00.000Z',
        title: 'Rebooked slot',
      },
    });
    expect(res.statusCode).toBe(201);
  });

  it('allows only one concurrent job to acquire the advisory lock', async () => {
    await setupUserAndRoom();
    const now = new Date('2026-01-15T12:00:00.000Z');
    const client = await h.pool.connect();
    try {
      await client.query('BEGIN');
      const lockRes = await client.query<{ acquired: boolean }>(
        'SELECT pg_try_advisory_xact_lock(7429104821) AS acquired',
      );
      expect(lockRes.rows[0]?.acquired).toBe(true);

      const blocked = await runBookingLifecycleOnce(h.pool, () => now);
      expect(blocked.acquired).toBe(false);

      await client.query('ROLLBACK');
    } finally {
      client.release();
    }

    const after = await runBookingLifecycleOnce(h.pool, () => now);
    expect(after.acquired).toBe(true);
  });

  it('never ends as noShow with checkedIn true when check-in races with the job', async () => {
    const { accessToken, userId, roomId } = await setupUserAndRoom();
    await setMode('auto_confirm_checkin', 15);

    const startAt = new Date('2026-01-15T10:00:00.000Z');
    const endAt = new Date('2026-01-15T11:00:00.000Z');
    const id = await insertBooking({
      roomId,
      userId,
      startAt,
      endAt,
      status: 'confirmed',
      checkedIn: false,
    });

    h.setNow(new Date('2026-01-15T10:15:00.000Z'));
    await Promise.all([
      app.inject({
        method: 'POST',
        url: `/v1/bookings/${id}/check-in`,
        headers: { authorization: `Bearer ${accessToken}` },
      }),
      runBookingLifecycleOnce(
        h.pool,
        () => new Date('2026-01-15T10:16:00.000Z'),
      ),
    ]);

    const final = await getBookingStatus(id);
    expect(final.status === 'noShow' && final.checkedIn).toBe(false);
  });
});

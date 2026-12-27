import { randomUUID } from 'node:crypto';
import type { FastifyInstance } from 'fastify';
import { Pool } from 'pg';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { buildApp } from '../../src/app.js';
import { signAccessToken } from '../../src/auth/jwt.js';
import { encodeCursor } from '../../src/pagination.js';
import { createTestHarness, type TestHarness } from './harness.js';

describe('bookings API', () => {
  let harness: TestHarness;
  let app: FastifyInstance;
  let adminToken: string;
  let adminId: string;
  let member1Token: string;
  let member1Id: string;
  let member2Token: string;
  let member2Id: string;

  async function refreshTokens(at: Date): Promise<void> {
    adminToken = (
      await signAccessToken(adminId, harness.config.jwtSecret, () => at)
    ).token;
    member1Token = (
      await signAccessToken(member1Id, harness.config.jwtSecret, () => at)
    ).token;
    member2Token = (
      await signAccessToken(member2Id, harness.config.jwtSecret, () => at)
    ).token;
  }

  beforeAll(async () => {
    harness = await createTestHarness();
    app = await harness.buildTestApp();

    // Create admin and two members
    const password = 'correct horse battery';
    const rAdmin = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'admin@example.test',
        password,
        fullName: 'Admin Example',
        employeeId: 'E001',
        department: 'Ops',
      },
    });
    expect(rAdmin.statusCode).toBe(201);
    adminId = (rAdmin.json() as { user: { id: string } }).user.id;
    await harness.pool.query("UPDATE users SET role = 'admin' WHERE id = $1", [
      adminId,
    ]);
    const lAdmin = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: { email: 'admin@example.test', password },
    });
    adminToken = (lAdmin.json() as { accessToken: string }).accessToken;

    const r1 = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'asha@example.test',
        password,
        fullName: 'Asha Example',
        employeeId: 'E002',
        department: 'Eng',
      },
    });
    expect(r1.statusCode).toBe(201);
    member1Token = (r1.json() as { accessToken: string }).accessToken;
    member1Id = (r1.json() as { user: { id: string } }).user.id;

    const r2 = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'dev@example.test',
        password,
        fullName: 'Dev Example',
        employeeId: 'E003',
        department: 'Eng',
      },
    });
    expect(r2.statusCode).toBe(201);
    member2Token = (r2.json() as { accessToken: string }).accessToken;
    member2Id = (r2.json() as { user: { id: string } }).user.id;

    // Create rooms
    for (const id of ['room-a', 'room-b', 'room-race', 'room-del']) {
      const res = await app.inject({
        method: 'PUT',
        url: `/v1/rooms/${id}`,
        headers: { authorization: `Bearer ${adminToken}` },
        payload: {
          name: `Room ${id}`,
          capacity: 10,
          location: 'Floor 1',
          amenityIds: [],
          isActive: true,
        },
      });
      expect(res.statusCode).toBe(200);
    }
  });

  afterAll(async () => {
    await app.close();
    await harness.close();
  });

  it('50 parallel creates for one slot give exactly one 201 and 49 409 room_taken', async () => {
    const results = await Promise.allSettled(
      Array.from({ length: 50 }, () =>
        app.inject({
          method: 'PUT',
          url: `/v1/bookings/${randomUUID()}`,
          headers: { authorization: `Bearer ${member1Token}` },
          payload: {
            roomId: 'room-a',
            startTime: '2026-01-15T11:00:00.000Z',
            endTime: '2026-01-15T12:00:00.000Z',
            title: 'Standup',
          },
        }),
      ),
    );

    const statuses = results.map((r) => {
      expect(r.status).toBe('fulfilled');
      return r.status === 'fulfilled' ? r.value.statusCode : 0;
    });
    expect(statuses.filter((s) => s === 201)).toHaveLength(1);
    expect(statuses.filter((s) => s === 409)).toHaveLength(49);
    expect(statuses.filter((s) => s >= 500)).toHaveLength(0);
  });

  it('20 parallel sends of the same create produce one row and all 200 or 201', async () => {
    const id = randomUUID();
    const results = await Promise.allSettled(
      Array.from({ length: 20 }, () =>
        app.inject({
          method: 'PUT',
          url: `/v1/bookings/${id}`,
          headers: { authorization: `Bearer ${member1Token}` },
          payload: {
            roomId: 'room-b',
            startTime: '2026-01-15T11:00:00.000Z',
            endTime: '2026-01-15T12:00:00.000Z',
            title: 'Idempotent',
          },
        }),
      ),
    );

    for (const r of results) {
      expect(r.status).toBe('fulfilled');
      if (r.status === 'fulfilled') {
        expect([200, 201]).toContain(r.value.statusCode);
      }
    }
    const count = await harness.pool.query(
      'SELECT count(*)::int AS c FROM bookings WHERE id = $1',
      [id],
    );
    expect(count.rows[0]?.c).toBe(1);
  });

  it("parallel moves of two bookings into each other's place end without 500", async () => {
    const id1 = randomUUID();
    const id2 = randomUUID();
    await app.inject({
      method: 'PUT',
      url: `/v1/bookings/${id1}`,
      headers: { authorization: `Bearer ${member1Token}` },
      payload: {
        roomId: 'room-race',
        startTime: '2026-01-15T11:00:00.000Z',
        endTime: '2026-01-15T12:00:00.000Z',
      },
    });
    await app.inject({
      method: 'PUT',
      url: `/v1/bookings/${id2}`,
      headers: { authorization: `Bearer ${member2Token}` },
      payload: {
        roomId: 'room-race',
        startTime: '2026-01-15T12:00:00.000Z',
        endTime: '2026-01-15T13:00:00.000Z',
      },
    });

    const [r1, r2] = await Promise.all([
      app.inject({
        method: 'PATCH',
        url: `/v1/bookings/${id1}`,
        headers: { authorization: `Bearer ${member1Token}` },
        payload: {
          startTime: '2026-01-15T12:00:00.000Z',
          endTime: '2026-01-15T13:00:00.000Z',
        },
      }),
      app.inject({
        method: 'PATCH',
        url: `/v1/bookings/${id2}`,
        headers: { authorization: `Bearer ${member2Token}` },
        payload: {
          startTime: '2026-01-15T11:00:00.000Z',
          endTime: '2026-01-15T12:00:00.000Z',
        },
      }),
    ]);
    expect(r1.statusCode).toBeLessThan(500);
    expect(r2.statusCode).toBeLessThan(500);
  });

  it('hides title and notes from other members and enforces transitions and approval mode', async () => {
    // Switch to approval mode
    await harness.pool.query(
      "UPDATE settings SET confirmation_mode = 'approval' WHERE id = 1",
    );

    const id = randomUUID();
    const created = await app.inject({
      method: 'PUT',
      url: `/v1/bookings/${id}`,
      headers: { authorization: `Bearer ${member1Token}` },
      payload: {
        roomId: 'room-b',
        startTime: '2026-01-15T13:00:00.000Z',
        endTime: '2026-01-15T14:00:00.000Z',
        title: 'Secret Sync',
        notes: 'Confidential',
      },
    });
    expect(created.statusCode).toBe(201);
    expect((created.json() as { status: string }).status).toBe('pending');

    // Other member sees null title/notes and gets 403 on patch/cancel/check-in/delete
    const getOther = await app.inject({
      method: 'GET',
      url: `/v1/bookings/${id}`,
      headers: { authorization: `Bearer ${member2Token}` },
    });
    expect(getOther.statusCode).toBe(200);
    expect((getOther.json() as { title: string | null }).title).toBeNull();
    expect((getOther.json() as { notes: string | null }).notes).toBeNull();

    const patchOther = await app.inject({
      method: 'PATCH',
      url: `/v1/bookings/${id}`,
      headers: { authorization: `Bearer ${member2Token}` },
      payload: { title: 'Hack' },
    });
    expect(patchOther.statusCode).toBe(403);

    // Member cannot approve
    const memberApprove = await app.inject({
      method: 'POST',
      url: `/v1/bookings/${id}/approve`,
      headers: { authorization: `Bearer ${member1Token}` },
    });
    expect(memberApprove.statusCode).toBe(403);

    // Admin approves
    const adminApprove = await app.inject({
      method: 'POST',
      url: `/v1/bookings/${id}/approve`,
      headers: { authorization: `Bearer ${adminToken}` },
    });
    expect(adminApprove.statusCode).toBe(200);
    expect((adminApprove.json() as { status: string }).status).toBe(
      'confirmed',
    );

    // Member moves confirmed booking -> returns to pending in approval mode
    const moved = await app.inject({
      method: 'PATCH',
      url: `/v1/bookings/${id}`,
      headers: { authorization: `Bearer ${member1Token}` },
      payload: {
        startTime: '2026-01-15T13:15:00.000Z',
        endTime: '2026-01-15T14:15:00.000Z',
      },
    });
    expect(moved.statusCode).toBe(200);
    expect((moved.json() as { status: string }).status).toBe('pending');

    // Admin approves again, then owner checks in
    await app.inject({
      method: 'POST',
      url: `/v1/bookings/${id}/approve`,
      headers: { authorization: `Bearer ${adminToken}` },
    });
    const shiftedNow = new Date('2026-01-15T13:10:00.000Z');
    harness.setNow(shiftedNow);
    await refreshTokens(shiftedNow);

    // Admin cannot check in on owner's behalf
    const adminCheckIn = await app.inject({
      method: 'POST',
      url: `/v1/bookings/${id}/check-in`,
      headers: { authorization: `Bearer ${adminToken}` },
    });
    expect(adminCheckIn.statusCode).toBe(403);

    const ownerCheckIn = await app.inject({
      method: 'POST',
      url: `/v1/bookings/${id}/check-in`,
      headers: { authorization: `Bearer ${member1Token}` },
    });
    expect(ownerCheckIn.statusCode).toBe(200);
    expect((ownerCheckIn.json() as { checkedIn: boolean }).checkedIn).toBe(
      true,
    );

    // Moving a checked-in booking is refused
    const moveCheckedIn = await app.inject({
      method: 'PATCH',
      url: `/v1/bookings/${id}`,
      headers: { authorization: `Bearer ${member1Token}` },
      payload: {
        startTime: '2026-01-15T13:30:00.000Z',
        endTime: '2026-01-15T14:30:00.000Z',
      },
    });
    expect(moveCheckedIn.statusCode).toBe(409);
    expect(
      (moveCheckedIn.json() as { error: { code: string } }).error.code,
    ).toBe('invalid_transition');
    const afterRefusedMove = await app.inject({
      method: 'GET',
      url: `/v1/bookings/${id}`,
      headers: { authorization: `Bearer ${member1Token}` },
    });
    expect(afterRefusedMove.statusCode).toBe(200);
    expect((afterRefusedMove.json() as { startTime: string }).startTime).toBe(
      '2026-01-15T13:15:00.000Z',
    );

    // Cancel and verify owner cannot delete finished booking, admin can
    const cancelled = await app.inject({
      method: 'POST',
      url: `/v1/bookings/${id}/cancel`,
      headers: { authorization: `Bearer ${member1Token}` },
    });
    expect(cancelled.statusCode).toBe(200);

    const ownerDel = await app.inject({
      method: 'DELETE',
      url: `/v1/bookings/${id}`,
      headers: { authorization: `Bearer ${member1Token}` },
    });
    expect(ownerDel.statusCode).toBe(409);

    const adminDel = await app.inject({
      method: 'DELETE',
      url: `/v1/bookings/${id}`,
      headers: { authorization: `Bearer ${adminToken}` },
    });
    expect(adminDel.statusCode).toBe(204);

    const restoredNow = new Date('2026-01-15T10:00:00.000Z');
    harness.setNow(restoredNow);
    await refreshTokens(restoredNow);
    await harness.pool.query(
      "UPDATE settings SET confirmation_mode = 'auto_confirm_checkin' WHERE id = 1",
    );
  });

  it('rejects deactivated person', async () => {
    await harness.pool.query(
      'UPDATE users SET is_active = false WHERE id = $1',
      [member2Id],
    );
    const res = await app.inject({
      method: 'PUT',
      url: `/v1/bookings/${randomUUID()}`,
      headers: { authorization: `Bearer ${member2Token}` },
      payload: {
        roomId: 'room-a',
        startTime: '2026-01-16T10:00:00.000Z',
        endTime: '2026-01-16T11:00:00.000Z',
      },
    });
    expect(res.statusCode).toBe(403);
    await harness.pool.query(
      'UPDATE users SET is_active = true WHERE id = $1',
      [member2Id],
    );
  });

  it('handles room deleted while bookings are being created without 500', async () => {
    const results = await Promise.all([
      app.inject({
        method: 'DELETE',
        url: '/v1/rooms/room-del',
        headers: { authorization: `Bearer ${adminToken}` },
      }),
      ...Array.from({ length: 10 }, () =>
        app.inject({
          method: 'PUT',
          url: `/v1/bookings/${randomUUID()}`,
          headers: { authorization: `Bearer ${member1Token}` },
          payload: {
            roomId: 'room-del',
            startTime: '2026-01-16T10:00:00.000Z',
            endTime: '2026-01-16T11:00:00.000Z',
          },
        }),
      ),
    ]);
    for (const r of results) {
      expect(r.statusCode).toBeLessThan(500);
    }
    const liveAfterDel = await harness.pool.query<{ cnt: number }>(
      "SELECT count(*)::int AS cnt FROM bookings WHERE room_id = 'room-del' AND status IN ('pending', 'confirmed')",
    );
    expect(liveAfterDel.rows[0]?.cnt).toBe(0);

    // Same race with time-only moves of existing bookings
    await harness.pool.query(
      "INSERT INTO rooms (id, name, capacity) VALUES ('room-del-move', 'Delete Move Room', 5) ON CONFLICT DO NOTHING",
    );
    const moveIds: string[] = [];
    for (let i = 0; i < 4; i++) {
      const bId = randomUUID();
      moveIds.push(bId);
      const createRes = await app.inject({
        method: 'PUT',
        url: `/v1/bookings/${bId}`,
        headers: { authorization: `Bearer ${member1Token}` },
        payload: {
          roomId: 'room-del-move',
          startTime: `2026-01-16T1${i}:00:00.000Z`,
          endTime: `2026-01-16T1${i}:30:00.000Z`,
        },
      });
      expect(createRes.statusCode).toBe(201);
    }
    const moveRaceResults = await Promise.all([
      app.inject({
        method: 'DELETE',
        url: '/v1/rooms/room-del-move',
        headers: { authorization: `Bearer ${adminToken}` },
      }),
      ...moveIds.map((bId, i) =>
        app.inject({
          method: 'PATCH',
          url: `/v1/bookings/${bId}`,
          headers: { authorization: `Bearer ${member1Token}` },
          payload: {
            startTime: `2026-01-16T1${i}:15:00.000Z`,
            endTime: `2026-01-16T1${i}:45:00.000Z`,
          },
        }),
      ),
    ]);
    for (const r of moveRaceResults) {
      expect(r.statusCode).toBeLessThan(500);
    }
    const liveAfterMoveDel = await harness.pool.query<{ cnt: number }>(
      "SELECT count(*)::int AS cnt FROM bookings WHERE room_id = 'room-del-move' AND status IN ('pending', 'confirmed')",
    );
    expect(liveAfterMoveDel.rows[0]?.cnt).toBe(0);
  });

  it('pages through many bookings with the same start and uses an index', async () => {
    // Insert 25 bookings with the exact same start_at in different rooms
    for (let i = 0; i < 25; i++) {
      const rId = `room-page-${i}`;
      await harness.pool.query(
        'INSERT INTO rooms (id, name, capacity) VALUES ($1, $2, 5) ON CONFLICT DO NOTHING',
        [rId, `Page Room ${i}`],
      );
      await harness.pool.query(
        `INSERT INTO bookings (id, room_id, user_id, start_at, end_at, held_from, held_to, status)
				 VALUES ($1, $2, $3, '2026-01-20T10:00:00.000Z', '2026-01-20T11:00:00.000Z', '2026-01-20T10:00:00.000Z', '2026-01-20T11:00:00.000Z', 'confirmed')`,
        [randomUUID(), rId, member1Id],
      );
    }

    const seen = new Set<string>();
    let cursor: string | undefined;
    for (let page = 0; page < 5; page++) {
      const qs = new URLSearchParams({
        from: '2026-01-20T09:00:00.000Z',
        to: '2026-01-20T12:00:00.000Z',
        limit: '10',
        ...(cursor ? { cursor } : {}),
      });
      const res = await app.inject({
        method: 'GET',
        url: `/v1/bookings?${qs.toString()}`,
        headers: { authorization: `Bearer ${member1Token}` },
      });
      expect(res.statusCode).toBe(200);
      const body = res.json() as {
        items: Array<{ id: string }>;
        nextCursor: string | null;
      };
      for (const item of body.items) {
        seen.add(item.id);
      }
      if (!body.nextCursor) {
        break;
      }
      cursor = body.nextCursor;
    }
    expect(seen.size).toBe(25);

    // Verify EXPLAIN uses an index on a few thousand rows
    await harness.pool.query(
      `INSERT INTO bookings (id, room_id, user_id, start_at, end_at, held_from, held_to, status)
			 SELECT gen_random_uuid(), 'room-a', $1,
			        '2026-03-01T00:00:00Z'::timestamptz + (g * interval '15 minutes'),
			        '2026-03-01T00:15:00Z'::timestamptz + (g * interval '15 minutes'),
			        '2026-03-01T00:00:00Z'::timestamptz + (g * interval '15 minutes'),
			        '2026-03-01T00:15:00Z'::timestamptz + (g * interval '15 minutes'),
			        'cancelled'
			 FROM generate_series(1, 2000) AS g`,
      [member1Id],
    );
    await harness.pool.query('ANALYZE bookings');
    const explain = await harness.pool.query(
      `EXPLAIN (FORMAT TEXT)
			 SELECT id FROM bookings
			 WHERE start_at < '2026-03-01T02:00:00Z'::timestamptz
			   AND end_at > '2026-03-01T01:00:00Z'::timestamptz
			 ORDER BY start_at ASC, id ASC
			 LIMIT 51`,
    );
    const planText = explain.rows
      .map((r) => String((r as { 'QUERY PLAN': string })['QUERY PLAN']))
      .join('\n');
    expect(planText).toMatch(/Index/i);
  });

  it('rejects invalid list cursors with 400', async () => {
    for (const badKey of ['1', '2026-02-31 10:00:00+00']) {
      const badCursor = encodeCursor({ key: badKey, id: randomUUID() });
      const res = await app.inject({
        method: 'GET',
        url: `/v1/bookings?mine=true&cursor=${encodeURIComponent(badCursor)}`,
        headers: { authorization: `Bearer ${member1Token}` },
      });
      expect(res.statusCode).toBe(400);
    }
  });

  it('filters list bookings with combined params, mine=true, and rejects unknown or partial range', async () => {
    const matchId = randomUUID();
    const otherRoomId = randomUUID();
    const otherStatusId = randomUUID();
    const otherUserId = randomUUID();

    await harness.pool.query(
      `INSERT INTO bookings (id, room_id, user_id, start_at, end_at, held_from, held_to, status)
			 VALUES
			   ($1, 'room-a', $5, '2026-01-22T10:00:00.000Z', '2026-01-22T11:00:00.000Z', '2026-01-22T10:00:00.000Z', '2026-01-22T11:00:00.000Z', 'confirmed'),
			   ($2, 'room-b', $5, '2026-01-22T10:00:00.000Z', '2026-01-22T11:00:00.000Z', '2026-01-22T10:00:00.000Z', '2026-01-22T11:00:00.000Z', 'confirmed'),
			   ($3, 'room-a', $5, '2026-01-22T10:00:00.000Z', '2026-01-22T11:00:00.000Z', '2026-01-22T10:00:00.000Z', '2026-01-22T11:00:00.000Z', 'cancelled'),
			   ($4, 'room-b', $6, '2026-01-22T12:00:00.000Z', '2026-01-22T13:00:00.000Z', '2026-01-22T12:00:00.000Z', '2026-01-22T13:00:00.000Z', 'confirmed')`,
      [matchId, otherRoomId, otherStatusId, otherUserId, member1Id, member2Id],
    );

    const filtered = await app.inject({
      method: 'GET',
      url: '/v1/bookings?from=2026-01-22T09:00:00.000Z&to=2026-01-22T12:00:00.000Z&roomId=room-a&status=confirmed&limit=10',
      headers: { authorization: `Bearer ${member1Token}` },
    });
    expect(filtered.statusCode).toBe(200);
    const filteredBody = filtered.json() as {
      items: Array<{ id: string }>;
    };
    expect(filteredBody.items.map((b) => b.id)).toEqual([matchId]);

    const mine = await app.inject({
      method: 'GET',
      url: '/v1/bookings?mine=true',
      headers: { authorization: `Bearer ${member1Token}` },
    });
    expect(mine.statusCode).toBe(200);
    const mineBody = mine.json() as {
      items: Array<{ id: string; userId: string }>;
    };
    expect(mineBody.items.length).toBeGreaterThanOrEqual(3);
    for (const item of mineBody.items) {
      expect(item.userId).toBe(member1Id);
    }
    expect(mineBody.items.some((b) => b.id === otherUserId)).toBe(false);

    const unknown = await app.inject({
      method: 'GET',
      url: '/v1/bookings?mine=true&unknownParam=1',
      headers: { authorization: `Bearer ${member1Token}` },
    });
    expect(unknown.statusCode).toBe(400);

    const partialRange = await app.inject({
      method: 'GET',
      url: '/v1/bookings?from=2026-01-22T09:00:00.000Z',
      headers: { authorization: `Bearer ${member1Token}` },
    });
    expect(partialRange.statusCode).toBe(400);
  });

  it('completes create, move, check-in, cancel and delete with dbPoolMax=1', async () => {
    await harness.pool.query(
      "UPDATE settings SET confirmation_mode = 'auto_confirm_checkin' WHERE id = 1",
    );
    const singlePool = new Pool({
      connectionString: harness.config.databaseUrl,
      max: 1,
    });
    const singlePoolApp = await buildApp({
      config: { ...harness.config, dbPoolMax: 1 },
      pool: singlePool,
      clock: () => new Date('2026-01-15T10:00:00.000Z'),
      logger: false,
    });
    try {
      const bId = randomUUID();
      const createRes = await singlePoolApp.inject({
        method: 'PUT',
        url: `/v1/bookings/${bId}`,
        headers: { authorization: `Bearer ${member1Token}` },
        payload: {
          roomId: 'room-a',
          startTime: '2026-01-15T10:15:00.000Z',
          endTime: '2026-01-15T11:00:00.000Z',
        },
      });
      expect(createRes.statusCode).toBe(201);

      const moveRes = await singlePoolApp.inject({
        method: 'PATCH',
        url: `/v1/bookings/${bId}`,
        headers: { authorization: `Bearer ${member1Token}` },
        payload: {
          startTime: '2026-01-15T10:00:00.000Z',
          endTime: '2026-01-15T11:00:00.000Z',
        },
      });
      expect(moveRes.statusCode).toBe(200);

      const checkInRes = await singlePoolApp.inject({
        method: 'POST',
        url: `/v1/bookings/${bId}/check-in`,
        headers: { authorization: `Bearer ${member1Token}` },
      });
      expect(checkInRes.statusCode).toBe(200);

      const cancelRes = await singlePoolApp.inject({
        method: 'POST',
        url: `/v1/bookings/${bId}/cancel`,
        headers: { authorization: `Bearer ${member1Token}` },
      });
      expect(cancelRes.statusCode).toBe(200);

      const deleteRes = await singlePoolApp.inject({
        method: 'DELETE',
        url: `/v1/bookings/${bId}`,
        headers: { authorization: `Bearer ${adminToken}` },
      });
      expect(deleteRes.statusCode).toBe(204);
    } finally {
      await singlePoolApp.close();
      await singlePool.end();
    }
  });
});

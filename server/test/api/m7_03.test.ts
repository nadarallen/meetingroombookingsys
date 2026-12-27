import { randomUUID } from 'node:crypto';
import type { FastifyInstance } from 'fastify';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { ApiError } from '../../src/errors.js';
import { encodeCursor } from '../../src/pagination.js';
import { UsersService } from '../../src/users/service.js';
import { createTestHarness, type TestHarness } from './harness.js';

const TEST_PASSWORD = 'correct horse battery';

describe('M7-03 Users, rooms, amenities, settings, images', () => {
  let harness: TestHarness;
  let app: FastifyInstance;
  let adminToken: string;
  let adminId: string;
  let memberToken: string;
  let memberId: string;

  beforeAll(async () => {
    harness = await createTestHarness();
    app = await harness.buildTestApp();

    const regAdmin = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'admin1@example.com',
        password: TEST_PASSWORD,
        fullName: 'Admin One',
        employeeId: 'E001',
        department: 'Ops',
      },
    });
    expect(regAdmin.statusCode).toBe(201);
    const adminBody = regAdmin.json();
    adminId = adminBody.user.id;
    await harness.pool.query("UPDATE users SET role = 'admin' WHERE id = $1", [
      adminId,
    ]);
    adminToken = adminBody.accessToken;

    const regMember = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'member1@example.com',
        password: TEST_PASSWORD,
        fullName: 'Member One',
        employeeId: 'E002',
        department: 'Eng',
      },
    });
    expect(regMember.statusCode).toBe(201);
    const memberBody = regMember.json();
    memberId = memberBody.user.id;
    memberToken = memberBody.accessToken;
  });

  afterAll(async () => {
    await app.close();
    await harness.close();
  });

  it('rejects unauthenticated requests on all protected routes', async () => {
    const routes: Array<{
      method: 'GET' | 'PUT' | 'PATCH' | 'POST' | 'DELETE';
      url: string;
      payload?: Record<string, unknown>;
    }> = [
      { method: 'GET', url: '/v1/users' },
      {
        method: 'PATCH',
        url: `/v1/users/${memberId}`,
        payload: { invalid: true },
      },
      {
        method: 'POST',
        url: `/v1/users/${memberId}/password-reset`,
        payload: { invalid: true },
      },
      { method: 'GET', url: '/v1/rooms' },
      {
        method: 'PUT',
        url: '/v1/rooms/r1',
        payload: { invalid: true },
      },
      { method: 'DELETE', url: '/v1/rooms/r1' },
      {
        method: 'PUT',
        url: '/v1/rooms/r1/image',
        payload: { invalid: true },
      },
      { method: 'GET', url: '/v1/amenities' },
      {
        method: 'PUT',
        url: '/v1/amenities/a1',
        payload: { invalid: true },
      },
      { method: 'DELETE', url: '/v1/amenities/a1' },
      { method: 'GET', url: '/v1/settings' },
      {
        method: 'PUT',
        url: '/v1/settings',
        payload: { invalid: true },
      },
    ];

    for (const route of routes) {
      const res = await app.inject({
        method: route.method,
        url: route.url,
        ...(route.payload !== undefined ? { payload: route.payload } : {}),
      });
      expect(res.statusCode).toBe(401);
      expect(res.json().error.code).toBe('unauthenticated');
    }
  });

  it('returns 403 forbidden for a member on every admin route', async () => {
    const adminRoutes: Array<{
      method: 'GET' | 'PUT' | 'PATCH' | 'POST' | 'DELETE';
      url: string;
      payload?: Record<string, unknown>;
    }> = [
      { method: 'GET', url: '/v1/users' },
      {
        method: 'PATCH',
        url: `/v1/users/${adminId}`,
        payload: { role: 'member' },
      },
      { method: 'POST', url: `/v1/users/${adminId}/password-reset` },
      {
        method: 'PUT',
        url: '/v1/rooms/r1',
        payload: {
          name: 'Room 1',
          capacity: 4,
          location: 'Floor 1',
          amenityIds: [],
          isActive: true,
        },
      },
      { method: 'DELETE', url: '/v1/rooms/r1' },
      { method: 'PUT', url: '/v1/rooms/r1/image' },
      {
        method: 'PUT',
        url: '/v1/amenities/a1',
        payload: { name: 'Whiteboard' },
      },
      { method: 'DELETE', url: '/v1/amenities/a1' },
      {
        method: 'PUT',
        url: '/v1/settings',
        payload: {
          businessStartHour: 8,
          businessEndHour: 20,
          maxBookingMinutes: 240,
          bookingHorizonDays: 30,
          confirmationMode: 'auto_confirm_checkin',
          checkInWindowMinutes: 15,
          reminderMinutesBefore: 15,
          siteUtcOffsetMinutes: 330,
        },
      },
    ];

    for (const route of adminRoutes) {
      const res = await app.inject({
        method: route.method,
        url: route.url,
        headers: { authorization: `Bearer ${memberToken}` },
        ...(route.payload !== undefined ? { payload: route.payload } : {}),
      });
      expect(res.statusCode).toBe(403);
      expect(res.json().error.code).toBe('forbidden');
    }
  });

  it('pages through 25 users with equal names in pages of 4 without skipping or repeating', async () => {
    for (let i = 0; i < 25; i++) {
      await harness.pool.query(
        `INSERT INTO users (id, email, password_hash, full_name, employee_id, department, role, is_active)
         VALUES ($1, $2, $3, $4, $5, $6, 'member', true)`,
        [
          randomUUID(),
          `equal-${i}@example.com`,
          'not-a-login-hash',
          'Same Name',
          `EQ${i}`,
          'QA',
        ],
      );
    }

    const seen = new Set<string>();
    let cursor: string | null = null;
    do {
      const url: string = cursor
        ? `/v1/users?query=Same%20Name&limit=4&cursor=${encodeURIComponent(cursor)}`
        : '/v1/users?query=Same%20Name&limit=4';
      const res = await app.inject({
        method: 'GET',
        url,
        headers: { authorization: `Bearer ${adminToken}` },
      });
      expect(res.statusCode).toBe(200);
      const body = res.json() as {
        items: Array<{ id: string }>;
        nextCursor: string | null;
      };
      for (const item of body.items) {
        expect(seen.has(item.id)).toBe(false);
        seen.add(item.id);
      }
      cursor = body.nextCursor;
    } while (cursor !== null);

    expect(seen.size).toBe(25);
  });

  it('prevents parallel last-admin demotion and blocks self-modification', async () => {
    const selfPatch = await app.inject({
      method: 'PATCH',
      url: `/v1/users/${adminId}`,
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { role: 'member' },
    });
    expect(selfPatch.statusCode).toBe(403);

    const selfReset = await app.inject({
      method: 'POST',
      url: `/v1/users/${adminId}/password-reset`,
      headers: { authorization: `Bearer ${adminToken}` },
    });
    expect(selfReset.statusCode).toBe(403);

    // Create a second admin and have both try to demote each other in parallel
    const regAdmin2 = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'admin2@example.com',
        password: TEST_PASSWORD,
        fullName: 'Admin Two',
        employeeId: 'E003',
        department: 'Ops',
      },
    });
    const admin2 = regAdmin2.json();
    await harness.pool.query("UPDATE users SET role = 'admin' WHERE id = $1", [
      admin2.user.id,
    ]);

    const [r1, r2] = await Promise.all([
      app.inject({
        method: 'PATCH',
        url: `/v1/users/${admin2.user.id}`,
        headers: { authorization: `Bearer ${adminToken}` },
        payload: { role: 'member' },
      }),
      app.inject({
        method: 'PATCH',
        url: `/v1/users/${adminId}`,
        headers: { authorization: `Bearer ${admin2.accessToken}` },
        payload: { role: 'member' },
      }),
    ]);

    const statuses = [r1.statusCode, r2.statusCode].sort();
    expect(statuses[0]).toBe(200);
    expect([403, 409]).toContain(statuses[1]);

    const activeAdmins = await harness.pool.query<{ count: number }>(
      "SELECT COUNT(*)::int AS count FROM users WHERE role = 'admin' AND is_active = true",
    );
    expect(activeAdmins.rows[0]?.count).toBe(1);

    // Ensure admin1 is admin again for subsequent tests
    await harness.pool.query("UPDATE users SET role = 'admin' WHERE id = $1", [
      adminId,
    ]);
  });

  it('returns 403 for a member sending an invalid body to an admin route', async () => {
    const res = await app.inject({
      method: 'PUT',
      url: '/v1/rooms/r-invalid',
      headers: { authorization: `Bearer ${memberToken}` },
      payload: { invalid: true },
    });
    expect(res.statusCode).toBe(403);
    expect(res.json().error.code).toBe('forbidden');
  });

  it('never deadlocks when two admins demote each other via UsersService.patch', async () => {
    const usersService = new UsersService(harness.pool, () => new Date());
    const regAdmin2 = await app.inject({
      method: 'POST',
      url: '/v1/auth/register',
      payload: {
        email: 'admin-race@example.com',
        password: TEST_PASSWORD,
        fullName: 'Admin Race',
        employeeId: 'ADM-RACE',
        department: 'Ops',
      },
    });
    const admin2Id = (regAdmin2.json() as { user: { id: string } }).user.id;

    for (let round = 0; round < 20; round++) {
      await harness.pool.query(
        "UPDATE users SET role = 'admin', is_active = true WHERE id = ANY($1::uuid[])",
        [[adminId, admin2Id]],
      );

      const results = await Promise.allSettled([
        usersService.patch(adminId, admin2Id, { role: 'member' }),
        usersService.patch(admin2Id, adminId, { role: 'member' }),
      ]);

      const fulfilled = results.filter((r) => r.status === 'fulfilled');
      const rejected = results.filter(
        (r): r is PromiseRejectedResult => r.status === 'rejected',
      );
      expect(fulfilled).toHaveLength(1);
      expect(rejected).toHaveLength(1);
      const err = rejected[0]?.reason;
      expect(err).toBeInstanceOf(ApiError);
      expect([403, 409]).toContain((err as ApiError).status);

      const activeAdmins = await harness.pool.query<{ count: number }>(
        "SELECT COUNT(*)::int AS count FROM users WHERE role = 'admin' AND is_active = true",
      );
      expect(activeAdmins.rows[0]?.count).toBe(1);
    }

    await harness.pool.query(
      "UPDATE users SET role = 'admin', is_active = true WHERE id = $1",
      [adminId],
    );
    await harness.pool.query('DELETE FROM users WHERE id = $1', [admin2Id]);
  });

  it('manages amenities, rooms, images, and settings', async () => {
    const putAmenity = await app.inject({
      method: 'PUT',
      url: '/v1/amenities/proj',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { name: 'Projector', description: '4K', icon: 'tv' },
    });
    expect(putAmenity.statusCode).toBe(200);

    const badRoom = await app.inject({
      method: 'PUT',
      url: '/v1/rooms/conf-a',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: {
        name: 'Conf A',
        capacity: 10,
        location: 'L1',
        amenityIds: ['missing-amenity'],
        isActive: true,
      },
    });
    expect(badRoom.statusCode).toBe(400);

    const putRoom = await app.inject({
      method: 'PUT',
      url: '/v1/rooms/conf-a',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: {
        name: 'Conf A',
        capacity: 10,
        location: 'L1',
        amenityIds: ['proj'],
        isActive: true,
      },
    });
    expect(putRoom.statusCode).toBe(200);

    // HTML with image/png header -> 415
    const fakePng = await app.inject({
      method: 'PUT',
      url: '/v1/rooms/conf-a/image',
      headers: {
        authorization: `Bearer ${adminToken}`,
        'content-type': 'image/png',
      },
      payload: Buffer.from('<html><body>not png</body></html>', 'utf8'),
    });
    expect(fakePng.statusCode).toBe(415);
    expect(fakePng.json().error.code).toBe('unsupported_type');

    // PNG header on >2MB payload -> 413
    const bigBuf = Buffer.alloc(2 * 1024 * 1024 + 10);
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]).copy(bigBuf);
    const tooBig = await app.inject({
      method: 'PUT',
      url: '/v1/rooms/conf-a/image',
      headers: {
        authorization: `Bearer ${adminToken}`,
        'content-type': 'application/octet-stream',
      },
      payload: bigBuf,
    });
    expect(tooBig.statusCode).toBe(413);
    expect(tooBig.json().error.code).toBe('too_large');

    // PNG header on just under 2MB payload -> 200
    const justUnderBuf = Buffer.alloc(2 * 1024 * 1024 - 16);
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]).copy(
      justUnderBuf,
    );
    const justUnderRes = await app.inject({
      method: 'PUT',
      url: '/v1/rooms/conf-a/image',
      headers: {
        authorization: `Bearer ${adminToken}`,
        'content-type': 'application/octet-stream',
      },
      payload: justUnderBuf,
    });
    expect(justUnderRes.statusCode).toBe(200);

    // Valid PNG upload + public fetch
    const validPng = Buffer.from([
      0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00,
    ]);
    const uploadRes = await app.inject({
      method: 'PUT',
      url: '/v1/rooms/conf-a/image',
      headers: {
        authorization: `Bearer ${adminToken}`,
        'content-type': 'application/octet-stream',
      },
      payload: validPng,
    });
    expect(uploadRes.statusCode).toBe(200);
    const { imageUrl } = uploadRes.json();
    expect(imageUrl).toMatch(/^\/v1\/images\//);

    const getImg = await app.inject({ method: 'GET', url: imageUrl });
    expect(getImg.statusCode).toBe(200);
    expect(getImg.headers['cache-control']).toBe(
      'public, max-age=31536000, immutable',
    );
    expect(getImg.headers['x-content-type-options']).toBe('nosniff');
    expect(getImg.headers['content-disposition']).toBe('inline');
    expect(getImg.headers['content-security-policy']).toBe(
      "default-src 'none'",
    );

    // Settings
    const putSettings = await app.inject({
      method: 'PUT',
      url: '/v1/settings',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: {
        businessStartHour: 9,
        businessEndHour: 18,
        maxBookingMinutes: 120,
        bookingHorizonDays: 14,
        confirmationMode: 'approval',
        checkInWindowMinutes: 15,
        reminderMinutesBefore: 10,
        siteUtcOffsetMinutes: 330,
      },
    });
    expect(putSettings.statusCode).toBe(200);
    expect(putSettings.json().businessStartHour).toBe(9);

    // Deleting room cancels upcoming live bookings
    const bookingId = randomUUID();
    await harness.pool.query(
      `INSERT INTO bookings (id, room_id, user_id, start_at, end_at, held_from, held_to, status)
       VALUES ($1, 'conf-a', $2, '2026-01-15T12:00:00Z', '2026-01-15T13:00:00Z', '2026-01-15T12:00:00Z', '2026-01-15T13:00:00Z', 'confirmed')`,
      [bookingId, memberId],
    );

    const delRoom = await app.inject({
      method: 'DELETE',
      url: '/v1/rooms/conf-a',
      headers: { authorization: `Bearer ${adminToken}` },
    });
    expect(delRoom.statusCode).toBe(204);

    const bookingRow = await harness.pool.query<{ status: string }>(
      'SELECT status FROM bookings WHERE id = $1',
      [bookingId],
    );
    expect(bookingRow.rows[0]?.status).toBe('cancelled');
  });

  it('rejects cursors with invalid id shape with 400 invalid_request', async () => {
    const badUserCursor = encodeCursor({ key: 'Asha', id: 'not-a-uuid' });
    const userRes = await app.inject({
      method: 'GET',
      url: `/v1/users?cursor=${encodeURIComponent(badUserCursor)}`,
      headers: { authorization: `Bearer ${adminToken}` },
    });
    expect(userRes.statusCode).toBe(400);
    expect(userRes.json().error.code).toBe('invalid_request');

    const badRoomCursor = encodeCursor({ key: 'Room', id: 'bad/id!' });
    const roomRes = await app.inject({
      method: 'GET',
      url: `/v1/rooms?cursor=${encodeURIComponent(badRoomCursor)}`,
      headers: { authorization: `Bearer ${adminToken}` },
    });
    expect(roomRes.statusCode).toBe(400);
    expect(roomRes.json().error.code).toBe('invalid_request');

    const amenityRes = await app.inject({
      method: 'GET',
      url: `/v1/amenities?cursor=${encodeURIComponent(badRoomCursor)}`,
      headers: { authorization: `Bearer ${adminToken}` },
    });
    expect(amenityRes.statusCode).toBe(400);
    expect(amenityRes.json().error.code).toBe('invalid_request');
  });

  it('rejects NUL characters in query, cursor key, and room/amenity text fields', async () => {
    const queryRes = await app.inject({
      method: 'GET',
      url: `/v1/users?query=${encodeURIComponent('bad\u0000query')}`,
      headers: { authorization: `Bearer ${adminToken}` },
    });
    expect(queryRes.statusCode).toBe(400);
    expect(queryRes.json().error.code).toBe('invalid_request');

    const nulCursor = encodeCursor({ key: 'bad\u0000key', id: adminId });
    const cursorRes = await app.inject({
      method: 'GET',
      url: `/v1/users?cursor=${encodeURIComponent(nulCursor)}`,
      headers: { authorization: `Bearer ${adminToken}` },
    });
    expect(cursorRes.statusCode).toBe(400);
    expect(cursorRes.json().error.code).toBe('invalid_request');

    const roomRes = await app.inject({
      method: 'PUT',
      url: '/v1/rooms/nul-room',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: {
        name: 'Room\u0000A',
        capacity: 4,
        location: 'Floor 1',
        amenityIds: [],
        isActive: true,
      },
    });
    expect(roomRes.statusCode).toBe(400);
    expect(roomRes.json().error.code).toBe('invalid_request');

    const amenityRes = await app.inject({
      method: 'PUT',
      url: '/v1/amenities/nul-amenity',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { name: 'Amenity\u0000A' },
    });
    expect(amenityRes.statusCode).toBe(400);
    expect(amenityRes.json().error.code).toBe('invalid_request');
  });

  it('pages across two rooms with 120-emoji names using limit=1', async () => {
    const emojiName1 = '🏢'.repeat(60);
    const emojiName2 = '🚪'.repeat(60);
    expect(emojiName1.length).toBe(120);
    expect(emojiName2.length).toBe(120);

    for (const [id, name] of [
      ['emoji-1', emojiName1],
      ['emoji-2', emojiName2],
    ] as const) {
      const putRes = await app.inject({
        method: 'PUT',
        url: `/v1/rooms/${id}`,
        headers: { authorization: `Bearer ${adminToken}` },
        payload: {
          name,
          capacity: 4,
          location: 'Floor 1',
          amenityIds: [],
          isActive: true,
        },
      });
      expect(putRes.statusCode).toBe(200);
    }

    const page1 = await app.inject({
      method: 'GET',
      url: '/v1/rooms?limit=1',
      headers: { authorization: `Bearer ${adminToken}` },
    });
    expect(page1.statusCode).toBe(200);
    const p1 = page1.json() as {
      items: Array<{ id: string }>;
      nextCursor: string | null;
    };
    expect(p1.nextCursor).not.toBeNull();

    const page2 = await app.inject({
      method: 'GET',
      url: `/v1/rooms?limit=1&cursor=${encodeURIComponent(p1.nextCursor ?? '')}`,
      headers: { authorization: `Bearer ${adminToken}` },
    });
    expect(page2.statusCode).toBe(200);
  });

  it('rejects invalid imageUrl paths and https URLs with credentials', async () => {
    for (const badUrl of [
      '/v1/images/not-a-uuid',
      'https://user:pass@example.com/room.png',
    ]) {
      const res = await app.inject({
        method: 'PUT',
        url: '/v1/rooms/bad-img-url',
        headers: { authorization: `Bearer ${adminToken}` },
        payload: {
          name: 'Bad Image URL Room',
          capacity: 4,
          location: 'Floor 1',
          imageUrl: badUrl,
          amenityIds: [],
          isActive: true,
        },
      });
      expect(res.statusCode).toBe(400);
      expect(res.json().error.code).toBe('invalid_request');
    }
  });
});

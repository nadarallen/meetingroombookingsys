import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  bookingData,
  inDayWindowContainingNow,
  seedBooking,
  slotFields,
  writeBooking,
} from './helpers.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rulesPath = path.resolve(__dirname, '../../firestore.rules');
const projectId = 'demo-mrbs';

const MEMBER_UID = 'user-member-1';
const OTHER_UID = 'user-member-2';
const ADMIN_UID = 'user-admin-1';

// 2026-07-01 local day at UTC+05:30:
// 2026-07-01T00:00:00+05:30 == 2026-06-30T18:30:00.000Z
// 2026-07-01T09:00:00Z == 14:30+05:30 (slot 58)
function utc(iso) {
  return new Date(iso);
}

/** @type {import('@firebase/rules-unit-testing').RulesTestEnvironment} */
let testEnv;

async function seedUsers() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await db.collection('users').doc(ADMIN_UID).set({
      fullName: 'Admin Example',
      email: 'admin@example.com',
      employeeId: 'EMP-0001',
      department: 'IT',
      role: 'admin',
    });
    await db.collection('users').doc(MEMBER_UID).set({
      fullName: 'Asha Example',
      email: 'asha@example.com',
      employeeId: 'EMP-1001',
      department: 'Engineering',
      role: 'member',
    });
    await db.collection('users').doc(OTHER_UID).set({
      fullName: 'Bala Example',
      email: 'bala@example.com',
      employeeId: 'EMP-1002',
      department: 'Product',
      role: 'member',
    });
  });
}

describe('Room-day slot integrity (ADR 0002)', () => {
  before(async () => {
    testEnv = await initializeTestEnvironment({
      projectId,
      firestore: {
        rules: fs.readFileSync(rulesPath, 'utf8'),
      },
    });
  });

  beforeEach(async () => {
    await testEnv.clearFirestore();
    await seedUsers();
  });

  after(async () => {
    await testEnv.cleanup();
  });

  describe('REFUSED', () => {
    it('refuses overlapping creates (same, partial, inside, around)', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const otherDb = testEnv.authenticatedContext(OTHER_UID).firestore();

      await assertSucceeds(
        writeBooking(
          memberDb,
          'b-base',
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-01T09:00:00.000Z'),
            endTime: utc('2026-07-01T10:00:00.000Z'),
          }),
        ),
      );

      const shapes = [
        ['same', '2026-07-01T09:00:00.000Z', '2026-07-01T10:00:00.000Z'],
        ['partial', '2026-07-01T09:30:00.000Z', '2026-07-01T10:30:00.000Z'],
        ['inside', '2026-07-01T09:15:00.000Z', '2026-07-01T09:45:00.000Z'],
        ['around', '2026-07-01T08:45:00.000Z', '2026-07-01T10:15:00.000Z'],
      ];
      for (const [label, s, e] of shapes) {
        await assertFails(
          writeBooking(
            otherDb,
            `b-${label}`,
            bookingData(OTHER_UID, { startTime: utc(s), endTime: utc(e) }),
          ),
        );
      }
    });

    it('refuses create without day write', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await assertFails(
        memberDb.collection('bookings').doc('b-no-day').set(bookingData(MEMBER_UID)),
      );
    });

    it('refuses wrong or missing day/slots on booking', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const base = bookingData(MEMBER_UID);
      const dayRef = memberDb.collection('rooms').doc(base.roomId).collection('days').doc(String(base.day));

      // Missing day
      const noDay = { ...base };
      delete noDay.day;
      let batch = memberDb.batch();
      batch.set(memberDb.collection('bookings').doc('b-missing-day'), noDay);
      batch.set(dayRef, { taken: base.slots, lastBooking: 'b-missing-day' });
      await assertFails(batch.commit());

      // Missing slots
      const noSlots = { ...base };
      delete noSlots.slots;
      batch = memberDb.batch();
      batch.set(memberDb.collection('bookings').doc('b-missing-slots'), noSlots);
      batch.set(dayRef, { taken: base.slots, lastBooking: 'b-missing-slots' });
      await assertFails(batch.commit());

      // Wrong day
      batch = memberDb.batch();
      batch.set(memberDb.collection('bookings').doc('b-wrong-day'), { ...base, day: base.day + 1 });
      batch.set(dayRef, { taken: base.slots, lastBooking: 'b-wrong-day' });
      await assertFails(batch.commit());

      // Wrong slots
      batch = memberDb.batch();
      batch.set(memberDb.collection('bookings').doc('b-wrong-slots'), { ...base, slots: [0, 1] });
      batch.set(dayRef, { taken: [0, 1], lastBooking: 'b-wrong-slots' });
      await assertFails(batch.commit());
    });

    it('refuses partial, extra or duplicate slots in the day doc', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const base = bookingData(MEMBER_UID);
      const dayRef = memberDb.collection('rooms').doc(base.roomId).collection('days').doc(String(base.day));

      for (const badTaken of [
        base.slots.slice(0, -1), // partial
        [...base.slots, 90], // extra
        [...base.slots, base.slots[0]], // duplicate
      ]) {
        const batch = memberDb.batch();
        batch.set(memberDb.collection('bookings').doc('b-bad-day'), base);
        batch.set(dayRef, { taken: badTaken, lastBooking: 'b-bad-day' });
        await assertFails(batch.commit());
      }
    });

    it('refuses two overlapping bookings in one batch', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const b1 = bookingData(MEMBER_UID);
      const dayRef = memberDb.collection('rooms').doc(b1.roomId).collection('days').doc(String(b1.day));
      const batch = memberDb.batch();
      batch.set(memberDb.collection('bookings').doc('b-dup-1'), b1);
      batch.set(memberDb.collection('bookings').doc('b-dup-2'), b1);
      batch.set(dayRef, { taken: b1.slots, lastBooking: 'b-dup-1' });
      await assertFails(batch.commit());
    });

    it('refuses move, extend, room change, cancel or delete without the day write', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const base = bookingData(MEMBER_UID);
      await assertSucceeds(writeBooking(memberDb, 'b-1', base));
      const ref = memberDb.collection('bookings').doc('b-1');

      // Move
      await assertFails(
        ref.set(
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-01T10:00:00.000Z'),
            endTime: utc('2026-07-01T11:00:00.000Z'),
          }),
        ),
      );
      // Extend
      await assertFails(
        ref.set(
          bookingData(MEMBER_UID, {
            endTime: utc('2026-07-01T10:30:00.000Z'),
          }),
        ),
      );
      // Room change
      await assertFails(ref.update({ roomId: 'room-beta' }));
      // Cancel
      await assertFails(ref.update({ status: 'cancelled' }));
      // Delete
      await assertFails(ref.delete());
    });

    it('refuses move that keeps old slots or moves onto another booking', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const otherDb = testEnv.authenticatedContext(OTHER_UID).firestore();

      const b1 = bookingData(MEMBER_UID);
      await assertSucceeds(writeBooking(memberDb, 'b-1', b1));
      const b2 = bookingData(OTHER_UID, {
        startTime: utc('2026-07-01T11:00:00.000Z'),
        endTime: utc('2026-07-01T12:00:00.000Z'),
      });
      await assertSucceeds(writeBooking(otherDb, 'b-2', b2));

      // Move that keeps old slots in day doc
      const moved = bookingData(MEMBER_UID, {
        startTime: utc('2026-07-01T10:00:00.000Z'),
        endTime: utc('2026-07-01T11:00:00.000Z'),
      });
      const dayRef = memberDb.collection('rooms').doc(b1.roomId).collection('days').doc(String(b1.day));
      const batch = memberDb.batch();
      batch.set(memberDb.collection('bookings').doc('b-1'), moved);
      batch.set(dayRef, {
        taken: [...b1.slots, ...moved.slots, ...b2.slots],
        lastBooking: 'b-1',
      });
      await assertFails(batch.commit());

      // Move onto another booking
      await assertFails(
        writeBooking(
          memberDb,
          'b-1',
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-01T11:00:00.000Z'),
            endTime: utc('2026-07-01T12:00:00.000Z'),
          }),
        ),
      );
    });

    it('refuses day doc write with no booking change or edit/delete by owner, other member or admin', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const otherDb = testEnv.authenticatedContext(OTHER_UID).firestore();
      const adminDb = testEnv.authenticatedContext(ADMIN_UID).firestore();

      const b1 = bookingData(MEMBER_UID);
      await assertSucceeds(writeBooking(memberDb, 'b-1', b1));
      const dayRef = (db) => db.collection('rooms').doc(b1.roomId).collection('days').doc(String(b1.day));

      // Reorder, lastBooking change, duplicates
      await assertFails(dayRef(memberDb).set({ taken: [...b1.slots].reverse(), lastBooking: 'b-1' }));
      await assertFails(dayRef(memberDb).set({ taken: b1.slots, lastBooking: 'b-other' }));
      await assertFails(dayRef(memberDb).set({ taken: [...b1.slots, b1.slots[0]], lastBooking: 'b-1' }));
      // Empty doc for unknown room or day
      await assertFails(
        memberDb.collection('rooms').doc('room-unknown').collection('days').doc(String(b1.day)).set({
          taken: [],
          lastBooking: 'b-1',
        }),
      );

      // Freeing or squatting slots by owner, other member, and admin
      for (const db of [memberDb, otherDb, adminDb]) {
        await assertFails(dayRef(db).set({ taken: [], lastBooking: 'b-1' }));
        await assertFails(dayRef(db).set({ taken: [...b1.slots, 10], lastBooking: 'b-1' }));
        await assertFails(dayRef(db).delete());
      }
    });

    it('refuses zero-padded day ID and extra day doc field', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const b1 = bookingData(MEMBER_UID);
      const batch1 = memberDb.batch();
      batch1.set(memberDb.collection('bookings').doc('b-pad'), b1);
      batch1.set(
        memberDb.collection('rooms').doc(b1.roomId).collection('days').doc(`0${b1.day}`),
        { taken: b1.slots, lastBooking: 'b-pad' },
      );
      await assertFails(batch1.commit());

      const batch2 = memberDb.batch();
      batch2.set(memberDb.collection('bookings').doc('b-extra'), b1);
      batch2.set(
        memberDb.collection('rooms').doc(b1.roomId).collection('days').doc(String(b1.day)),
        { taken: b1.slots, lastBooking: 'b-extra', extra: true },
      );
      await assertFails(batch2.commit());
    });

    it('refuses crossing local midnight', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      // 18:15Z is 23:45+05:30; 18:45Z is 00:15+05:30 next day
      await assertFails(
        writeBooking(
          memberDb,
          'b-midnight',
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-01T18:15:00.000Z'),
            endTime: utc('2026-07-01T18:45:00.000Z'),
          }),
        ),
      );
    });

    it('refuses over max length for member AND admin, on create and extend, and respects custom maxBookingMinutes', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const adminDb = testEnv.authenticatedContext(ADMIN_UID).firestore();

      // Default 240 min -> 255 min refused on create
      await assertFails(
        writeBooking(
          memberDb,
          'b-long-m',
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-01T04:00:00.000Z'),
            endTime: utc('2026-07-01T08:15:00.000Z'),
          }),
        ),
      );
      await assertFails(
        writeBooking(
          adminDb,
          'b-long-a',
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-01T04:00:00.000Z'),
            endTime: utc('2026-07-01T08:15:00.000Z'),
          }),
        ),
      );

      // Refused on extend
      await assertSucceeds(
        writeBooking(
          memberDb,
          'b-ext',
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-01T04:00:00.000Z'),
            endTime: utc('2026-07-01T08:00:00.000Z'),
          }),
        ),
      );
      await assertFails(
        writeBooking(
          memberDb,
          'b-ext',
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-01T04:00:00.000Z'),
            endTime: utc('2026-07-01T08:15:00.000Z'),
          }),
        ),
      );

      // Custom maxBookingMinutes = 60
      await assertSucceeds(
        adminDb.collection('settings').doc('app').set({ maxBookingMinutes: 60 }),
      );
      await assertFails(
        writeBooking(
          memberDb,
          'b-custom-over',
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-01T09:00:00.000Z'),
            endTime: utc('2026-07-01T10:15:00.000Z'),
          }),
        ),
      );
    });

    it('refuses owner deleting terminal booking, deactivated user create, and writes to slotLocks', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await seedBooking(
        testEnv,
        'b-term',
        bookingData(MEMBER_UID, { status: 'cancelled' }),
      );
      await assertFails(writeBooking(memberDb, 'b-term', null));

      await testEnv.withSecurityRulesDisabled(async (context) => {
        await context.firestore().collection('users').doc(OTHER_UID).update({ isActive: false });
      });
      const otherDb = testEnv.authenticatedContext(OTHER_UID).firestore();
      await assertFails(writeBooking(otherDb, 'b-deact', bookingData(OTHER_UID)));

      await assertFails(
        memberDb.collection('slotLocks').doc('lock-1').set({ bookingId: 'b-term' }),
      );
    });
  });

  describe('ALLOWED', () => {
    it('allows create, adjacent create, and bookings ending/starting at local midnight', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await assertSucceeds(
        writeBooking(
          memberDb,
          'b-1',
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-01T09:00:00.000Z'),
            endTime: utc('2026-07-01T10:00:00.000Z'),
          }),
        ),
      );
      // Adjacent
      await assertSucceeds(
        writeBooking(
          memberDb,
          'b-2',
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-01T10:00:00.000Z'),
            endTime: utc('2026-07-01T11:00:00.000Z'),
          }),
        ),
      );
      // Ending exactly at local midnight (18:30Z)
      await assertSucceeds(
        writeBooking(
          memberDb,
          'b-end-mid',
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-01T17:30:00.000Z'),
            endTime: utc('2026-07-01T18:30:00.000Z'),
          }),
        ),
      );
      // Starting exactly at local midnight (18:30Z)
      await assertSucceeds(
        writeBooking(
          memberDb,
          'b-start-mid',
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-01T18:30:00.000Z'),
            endTime: utc('2026-07-01T19:30:00.000Z'),
          }),
        ),
      );
    });

    it('allows move same day (overlapping old slots), move to another day, move to another room, cancel, and delete', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const adminDb = testEnv.authenticatedContext(ADMIN_UID).firestore();

      await assertSucceeds(
        writeBooking(
          memberDb,
          'b-move',
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-01T09:00:00.000Z'),
            endTime: utc('2026-07-01T10:00:00.000Z'),
          }),
        ),
      );
      // Same day overlapping old slots
      await assertSucceeds(
        writeBooking(
          memberDb,
          'b-move',
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-01T09:30:00.000Z'),
            endTime: utc('2026-07-01T10:30:00.000Z'),
          }),
        ),
      );
      // Another day
      await assertSucceeds(
        writeBooking(
          memberDb,
          'b-move',
          bookingData(MEMBER_UID, {
            startTime: utc('2026-07-02T09:00:00.000Z'),
            endTime: utc('2026-07-02T10:00:00.000Z'),
          }),
        ),
      );
      // Another room
      await assertSucceeds(
        writeBooking(
          memberDb,
          'b-move',
          bookingData(MEMBER_UID, {
            roomId: 'room-beta',
            startTime: utc('2026-07-02T09:00:00.000Z'),
            endTime: utc('2026-07-02T10:00:00.000Z'),
          }),
        ),
      );
      // Title edit with no day write
      await assertSucceeds(
        memberDb.collection('bookings').doc('b-move').update({ title: 'Renamed' }),
      );
      // Cancel and slot reuse
      await assertSucceeds(
        writeBooking(
          memberDb,
          'b-move',
          bookingData(MEMBER_UID, {
            roomId: 'room-beta',
            status: 'cancelled',
            title: 'Renamed',
            startTime: utc('2026-07-02T09:00:00.000Z'),
            endTime: utc('2026-07-02T10:00:00.000Z'),
          }),
        ),
      );
      await assertSucceeds(
        writeBooking(
          memberDb,
          'b-reuse',
          bookingData(MEMBER_UID, {
            roomId: 'room-beta',
            startTime: utc('2026-07-02T09:00:00.000Z'),
            endTime: utc('2026-07-02T10:00:00.000Z'),
          }),
        ),
      );
      // Delete by owner and admin
      await assertSucceeds(writeBooking(memberDb, 'b-reuse', null));
      await assertSucceeds(writeBooking(adminDb, 'b-move', null));
    });

    it('allows noShow and completed after start/end releasing slots, admin create/reject, approval flow, and unaligned times', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const adminDb = testEnv.authenticatedContext(ADMIN_UID).firestore();

      const pastStart = new Date(Date.now() - 120 * 60000);
      const pastEnd = new Date(Date.now() - 60 * 60000);
      await seedBooking(
        testEnv,
        'b-comp',
        bookingData(MEMBER_UID, { status: 'confirmed', startTime: pastStart, endTime: pastEnd }),
      );
      await assertSucceeds(
        writeBooking(
          memberDb,
          'b-comp',
          bookingData(MEMBER_UID, { status: 'completed', startTime: pastStart, endTime: pastEnd }),
        ),
      );

      await seedBooking(
        testEnv,
        'b-ns',
        bookingData(MEMBER_UID, { status: 'confirmed', startTime: pastStart, endTime: pastEnd }),
      );
      await assertSucceeds(
        writeBooking(
          memberDb,
          'b-ns',
          bookingData(MEMBER_UID, { status: 'noShow', startTime: pastStart, endTime: pastEnd }),
        ),
      );

      // Admin create for a member + reject
      await assertSucceeds(
        writeBooking(
          adminDb,
          'b-adm',
          bookingData(MEMBER_UID, { status: 'pending' }),
        ),
      );
      await assertSucceeds(
        writeBooking(
          adminDb,
          'b-adm',
          bookingData(MEMBER_UID, { status: 'rejected' }),
        ),
      );

      // Approval mode flow
      await assertSucceeds(
        adminDb.collection('settings').doc('app').set({ confirmationMode: 'approval' }),
      );
      const win = inDayWindowContainingNow();
      await assertSucceeds(
        writeBooking(memberDb, 'b-app', bookingData(MEMBER_UID, { status: 'pending', ...win })),
      );
      await assertSucceeds(
        adminDb.collection('bookings').doc('b-app').update({ status: 'confirmed' }),
      );

      // Unaligned times taking whole slots (09:05 -> 09:20 takes 2 slots)
      const unaligned = bookingData(MEMBER_UID, {
        startTime: utc('2026-07-03T09:05:00.000Z'),
        endTime: utc('2026-07-03T09:20:00.000Z'),
      });
      assert.equal(unaligned.slots.length, 2);
      await assertSucceeds(writeBooking(memberDb, 'b-unaligned', unaligned));
    });
  });

  describe('CONCURRENCY', () => {
    async function bookWithRetry(db, id, data, maxAttempts = 20) {
      const dayRef = db.collection('rooms').doc(data.roomId).collection('days').doc(String(data.day));
      const bookingRef = db.collection('bookings').doc(id);

      for (let attempt = 1; attempt <= maxAttempts; attempt += 1) {
        const snap = await dayRef.get();
        const taken = snap.exists ? (snap.data().taken ?? []) : [];
        const takenSet = new Set(taken);
        if (data.slots.some((s) => takenSet.has(s))) {
          return { ok: false, reason: 'conflict' };
        }
        try {
          await db.runTransaction(async (txn) => {
            const txDay = await txn.get(dayRef);
            const current = txDay.exists ? (txDay.data().taken ?? []) : [];
            const nextSet = new Set(current);
            for (const s of data.slots) {
              if (nextSet.has(s)) throw new Error('CONFLICT');
              nextSet.add(s);
            }
            txn.set(dayRef, {
              taken: Array.from(nextSet).sort((a, b) => a - b),
              lastBooking: id,
            });
            txn.set(bookingRef, data);
          });
          return { ok: true };
        } catch (err) {
          if (err.message === 'CONFLICT') {
            return { ok: false, reason: 'conflict' };
          }
          if (attempt === maxAttempts) throw err;
          await new Promise((r) => setTimeout(r, 10 + Math.random() * 30));
        }
      }
      return { ok: false, reason: 'exhausted' };
    }

    it('10 clients booking different slots of one room-day all succeed', async () => {
      const dayStart = utc('2026-07-04T04:00:00.000Z').getTime();
      const tasks = Array.from({ length: 10 }, (_, i) => {
        const uid = `conc-user-${i}`;
        const db = testEnv.authenticatedContext(uid).firestore();
        const data = bookingData(uid, {
          startTime: new Date(dayStart + i * 15 * 60000),
          endTime: new Date(dayStart + (i + 1) * 15 * 60000),
        });
        return bookWithRetry(db, `b-conc-${i}`, data);
      });
      const results = await Promise.all(tasks);
      assert.equal(results.filter((r) => r.ok).length, 10);
    });

    it('5 clients for the same slot give exactly one winner and day doc equals union of live bookings', async () => {
      const start = utc('2026-07-05T09:00:00.000Z');
      const end = utc('2026-07-05T09:30:00.000Z');
      const { day, slots } = slotFields(start, end);

      const results = await Promise.all(
        Array.from({ length: 5 }, (_, i) => {
          const uid = `race-user-${i}`;
          const db = testEnv.authenticatedContext(uid).firestore();
          return bookWithRetry(
            db,
            `b-race-${i}`,
            bookingData(uid, { startTime: start, endTime: end }),
          );
        }),
      );
      assert.equal(results.filter((r) => r.ok).length, 1);

      const adminDb = testEnv.authenticatedContext(ADMIN_UID).firestore();
      const daySnap = await adminDb
        .collection('rooms')
        .doc('room-alpha')
        .collection('days')
        .doc(String(day))
        .get();
      assert.deepEqual(daySnap.data().taken, slots);
    });
  });

  describe('HEADROOM', () => {
    it('succeeds with 25 extra trivial conditions on create, update and delete', async () => {
      const original = fs.readFileSync(rulesPath, 'utf8');
      const extra = '        && request.auth.uid != "zz"\n'.repeat(25);
      const patched = original
        .replace(
          '&& dayChanged(bookingId, request.resource.data.roomId, request.resource.data.day, [], heldSlots(request.resource.data));',
          `${extra}        && dayChanged(bookingId, request.resource.data.roomId, request.resource.data.day, [], heldSlots(request.resource.data));`,
        )
        .replace(
          '&& movedDaysMatch(bookingId);',
          `${extra}        && movedDaysMatch(bookingId);`,
        )
        .replace(
          '&& dayChanged(bookingId, resource.data.roomId, resource.data.get(\'day\', 0), heldSlots(resource.data), []);',
          `${extra}        && dayChanged(bookingId, resource.data.roomId, resource.data.get('day', 0), heldSlots(resource.data), []);`,
        );

      assert.notEqual(patched, original, 'Headroom rules patch must modify the rules text');

      const headroomEnv = await initializeTestEnvironment({
        projectId: 'demo-mrbs-headroom',
        firestore: { rules: patched },
      });
      try {
        await headroomEnv.withSecurityRulesDisabled(async (context) => {
          const db = context.firestore();
          await db.collection('users').doc(ADMIN_UID).set({
            fullName: 'Admin Example',
            email: 'admin@example.com',
            employeeId: 'EMP-0001',
            department: 'IT',
            role: 'admin',
          });
          await db.collection('settings').doc('app').set({
            confirmationMode: 'approval',
          });
        });

        const adminDb = headroomEnv.authenticatedContext(ADMIN_UID).firestore();
        await assertSucceeds(
          writeBooking(
            adminDb,
            'b-headroom',
            bookingData(MEMBER_UID, {
              status: 'pending',
              startTime: utc('2026-07-06T09:00:00.000Z'),
              endTime: utc('2026-07-06T10:00:00.000Z'),
            }),
          ),
        );
        await assertSucceeds(
          writeBooking(
            adminDb,
            'b-headroom',
            bookingData(MEMBER_UID, {
              roomId: 'room-beta',
              status: 'pending',
              startTime: utc('2026-07-07T09:00:00.000Z'),
              endTime: utc('2026-07-07T10:00:00.000Z'),
            }),
          ),
        );
        await assertSucceeds(
          adminDb.collection('bookings').doc('b-headroom').update({ status: 'confirmed' }),
        );
        await assertSucceeds(writeBooking(adminDb, 'b-headroom', null));
      } finally {
        await headroomEnv.cleanup();
      }
    });
  });
});

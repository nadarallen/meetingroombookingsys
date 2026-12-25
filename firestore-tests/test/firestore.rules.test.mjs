import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rulesPath = path.resolve(__dirname, '../../firestore.rules');
const projectId = 'demo-mrbs';

const MEMBER_UID = 'user-member-1';
const OTHER_UID = 'user-member-2';
const ADMIN_UID = 'user-admin-1';

/** @type {import('@firebase/rules-unit-testing').RulesTestEnvironment} */
let testEnv;

function validBookingCloudMap(userId, overrides = {}) {
  const start = new Date('2026-07-01T09:00:00.000Z');
  const end = new Date('2026-07-01T10:00:00.000Z');
  return {
    roomId: 'room-alpha',
    userId,
    startTime: start,
    endTime: end,
    status: 'pending',
    title: 'Design Sync',
    notes: null,
    createdAt: new Date('2026-07-01T08:00:00.000Z'),
    updatedAt: new Date('2026-07-01T08:00:00.000Z'),
    metadata: {},
    syncStatus: 'synced',
    noShowRiskScore: null,
    checkedIn: null,
    ...overrides,
  };
}

function validRoomCloudMap(overrides = {}) {
  return {
    name: 'Boardroom Alpha',
    capacity: 12,
    location: 'Floor 3',
    description: 'Main conference room',
    imageUrl: null,
    amenityIds: ['am-projector'],
    latitude: null,
    longitude: null,
    isActive: true,
    updatedAt: new Date('2026-07-01T08:00:00.000Z'),
    ...overrides,
  };
}

function validAmenityCloudMap(overrides = {}) {
  return {
    name: 'Projector',
    description: '4K Laser Projector',
    icon: 'cast',
    metadata: {},
    updatedAt: new Date('2026-07-01T08:00:00.000Z'),
    ...overrides,
  };
}

async function seedAdminDoc(uid = ADMIN_UID) {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await context.firestore().collection('users').doc(uid).set({
      fullName: 'Admin Example',
      email: 'admin@example.com',
      employeeId: 'EMP-0001',
      department: 'IT',
      role: 'admin',
    });
  });
}

async function seedMemberDoc(uid = MEMBER_UID, extra = {}) {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await context.firestore().collection('users').doc(uid).set({
      fullName: 'Asha Example',
      email: 'asha@example.com',
      employeeId: 'EMP-1001',
      department: 'Engineering',
      role: 'member',
      ...extra,
    });
  });
}

describe('Firestore Security Rules', () => {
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
    await seedAdminDoc();
  });

  after(async () => {
    await testEnv.cleanup();
  });

  describe('unauthenticated access', () => {
    it('unauthenticated read denied', async () => {
      await testEnv.withSecurityRulesDisabled(async (context) => {
        const db = context.firestore();
        await db.collection('rooms').doc('room-1').set(validRoomCloudMap());
        await db.collection('amenities').doc('am-1').set(validAmenityCloudMap());
        await db
          .collection('bookings')
          .doc('b-1')
          .set(validBookingCloudMap(MEMBER_UID));
        await db.collection('notifications').doc('n-1').set({
          targetUserId: MEMBER_UID,
          title: 'Notice',
          body: 'Room updated',
          read: false,
        });
      });

      const unauthDb = testEnv.unauthenticatedContext().firestore();
      await assertFails(unauthDb.collection('users').doc(ADMIN_UID).get());
      await assertFails(unauthDb.collection('rooms').doc('room-1').get());
      await assertFails(unauthDb.collection('amenities').doc('am-1').get());
      await assertFails(unauthDb.collection('bookings').doc('b-1').get());
      await assertFails(unauthDb.collection('notifications').doc('n-1').get());

      await assertFails(
        unauthDb.collection('users').doc('anon').set({
          fullName: 'Anon',
          email: 'anon@example.com',
          employeeId: 'E0',
          department: 'None',
          role: 'member',
        }),
      );
      await assertFails(
        unauthDb.collection('bookings').doc('b-2').set(validBookingCloudMap('anon')),
      );
    });
  });

  describe('users collection', () => {
    it('allows legitimate registration payload with role member', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await assertSucceeds(
        memberDb.collection('users').doc(MEMBER_UID).set(
          {
            fullName: 'Asha Example',
            email: 'asha@example.com',
            employeeId: 'EMP-1001',
            department: 'Engineering',
            role: 'member',
          },
          { merge: true },
        ),
      );
    });

    it('allows legitimate self profile update without changing role', async () => {
      await seedMemberDoc(MEMBER_UID, { isActive: false, isAdmin: false });
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await assertSucceeds(
        memberDb.collection('users').doc(MEMBER_UID).set(
          {
            fullName: 'Asha Updated',
            email: 'asha@example.com',
            employeeId: 'EMP-1001',
            department: 'Product',
            role: 'member',
          },
          { merge: true },
        ),
      );

      // Non-merging overwrite cannot strip admin-managed fields like isActive.
      await assertFails(
        memberDb.collection('users').doc(MEMBER_UID).set({
          fullName: 'Asha Updated',
          email: 'asha@example.com',
          employeeId: 'EMP-1001',
          department: 'Product',
          role: 'member',
        }),
      );

      // Admin updating own profile keeps role: admin.
      const adminDb = testEnv.authenticatedContext(ADMIN_UID).firestore();
      await assertSucceeds(
        adminDb.collection('users').doc(ADMIN_UID).set(
          {
            fullName: 'Admin Updated',
            email: 'admin@example.com',
            employeeId: 'EMP-0001',
            department: 'IT',
            role: 'admin',
          },
          { merge: true },
        ),
      );
    });

    it('allows legitimate FCM token update by member and admin', async () => {
      await seedMemberDoc(MEMBER_UID, { isActive: true, isAdmin: false });
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await assertSucceeds(
        memberDb.collection('users').doc(MEMBER_UID).update({
          fcmToken: 'fake-fcm-token-123',
          fcmTokenUpdatedAt: new Date(),
        }),
      );

      const adminDb = testEnv.authenticatedContext(ADMIN_UID).firestore();
      await assertSucceeds(
        adminDb.collection('users').doc(ADMIN_UID).update({
          fcmToken: 'admin-fcm-token-456',
          fcmTokenUpdatedAt: new Date(),
        }),
      );
    });

    it('allows admin to read and update another user (AppUser cloud shape)', async () => {
      await seedMemberDoc(MEMBER_UID);
      const adminDb = testEnv.authenticatedContext(ADMIN_UID).firestore();
      await assertSucceeds(adminDb.collection('users').get());
      await assertSucceeds(
        adminDb.collection('users').doc(MEMBER_UID).set(
          {
            email: 'asha@example.com',
            displayName: 'Asha Example',
            department: 'Engineering',
            photoUrl: null,
            role: 'admin',
            createdAt: new Date('2026-07-01T08:00:00.000Z'),
            updatedAt: new Date('2026-07-01T09:00:00.000Z'),
            isActive: true,
            isAdmin: true,
          },
          { merge: true },
        ),
      );
    });

    it('member cannot create own user doc with role admin', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await assertFails(
        memberDb.collection('users').doc(MEMBER_UID).set({
          fullName: 'Asha Example',
          email: 'asha@example.com',
          employeeId: 'EMP-1001',
          department: 'Engineering',
          role: 'admin',
        }),
      );
    });

    it('member cannot create own user doc with missing, non-member, or extra privilege fields', async () => {
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();

      // Omitting role
      await assertFails(
        memberDb.collection('users').doc(MEMBER_UID).set({
          fullName: 'Asha Example',
          email: 'asha@example.com',
          employeeId: 'EMP-1001',
          department: 'Engineering',
        }),
      );

      // Case / arbitrary role values
      for (const badRole of ['ADMIN', 'Admin', 'owner', '', null, 1]) {
        await assertFails(
          memberDb.collection('users').doc(MEMBER_UID).set({
            fullName: 'Asha Example',
            email: 'asha@example.com',
            employeeId: 'EMP-1001',
            department: 'Engineering',
            role: badRole,
          }),
        );
      }

      // Adding isAdmin: true alongside role: member
      await assertFails(
        memberDb.collection('users').doc(MEMBER_UID).set({
          fullName: 'Asha Example',
          email: 'asha@example.com',
          employeeId: 'EMP-1001',
          department: 'Engineering',
          role: 'member',
          isAdmin: true,
        }),
      );
    });

    it('member cannot update own role', async () => {
      await seedMemberDoc(MEMBER_UID);
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();

      await assertFails(
        memberDb.collection('users').doc(MEMBER_UID).update({ role: 'admin' }),
      );
      await assertFails(
        memberDb
          .collection('users')
          .doc(MEMBER_UID)
          .set({ role: 'admin' }, { merge: true }),
      );
      // Overwrite omitting role
      await assertFails(
        memberDb.collection('users').doc(MEMBER_UID).set({
          fullName: 'Asha Example',
          email: 'asha@example.com',
          employeeId: 'EMP-1001',
          department: 'Engineering',
        }),
      );
      // Adding isAdmin or arbitrary fields on update
      await assertFails(
        memberDb.collection('users').doc(MEMBER_UID).update({ isAdmin: true }),
      );
      await assertFails(
        memberDb.collection('users').doc(MEMBER_UID).update({ permissions: ['admin'] }),
      );

      // Legacy doc missing role cannot be escalated to admin or left without role
      await testEnv.withSecurityRulesDisabled(async (context) => {
        await context.firestore().collection('users').doc('legacy-member').set({
          fullName: 'Legacy User',
          email: 'legacy@example.com',
        });
      });
      const legacyDb = testEnv.authenticatedContext('legacy-member').firestore();
      await assertFails(
        legacyDb.collection('users').doc('legacy-member').update({ role: 'admin' }),
      );
      await assertFails(
        legacyDb.collection('users').doc('legacy-member').update({ fullName: 'Updated' }),
      );
      await assertSucceeds(
        legacyDb.collection('users').doc('legacy-member').update({ role: 'member' }),
      );
    });

    it('member cannot delete own user doc or read/write another user doc', async () => {
      await seedMemberDoc(MEMBER_UID);
      await seedMemberDoc(OTHER_UID);
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();

      // Blocks delete-then-recreate attack
      await assertFails(memberDb.collection('users').doc(MEMBER_UID).delete());
      // Blocks reading another user or listing users
      await assertFails(memberDb.collection('users').doc(OTHER_UID).get());
      await assertFails(memberDb.collection('users').get());
      // Blocks writing another user
      await assertFails(
        memberDb.collection('users').doc(OTHER_UID).update({ fullName: 'Hijacked' }),
      );
    });
  });

  describe('admin own user document', () => {
    function adminOwnDoc() {
      return testEnv.authenticatedContext(ADMIN_UID).firestore()
        .collection('users').doc(ADMIN_UID);
    }

    it('admin cannot change or remove own role', async () => {
      await assertFails(adminOwnDoc().update({ role: 'member' }));
      await assertFails(adminOwnDoc().set({ fullName: 'Admin Example' }));
    });

    it('admin cannot change own active state', async () => {
      await assertFails(adminOwnDoc().update({ active: false }));
      await assertFails(adminOwnDoc().update({ isActive: false }));
    });

    it('admin can still edit own profile', async () => {
      await assertSucceeds(
        adminOwnDoc().update({ fullName: 'Admin Renamed', department: 'Ops' }),
      );
    });

    it("admin can change another user's role and active state", async () => {
      await seedMemberDoc(MEMBER_UID);
      const other = testEnv.authenticatedContext(ADMIN_UID).firestore()
        .collection('users').doc(MEMBER_UID);
      await assertSucceeds(other.update({ role: 'admin' }));
      await assertSucceeds(other.update({ isActive: false }));
    });

    it('admin cannot delete own user doc but can delete another', async () => {
      await seedMemberDoc(MEMBER_UID);
      await assertFails(adminOwnDoc().delete());
      await assertSucceeds(
        testEnv.authenticatedContext(ADMIN_UID).firestore()
          .collection('users').doc(MEMBER_UID).delete(),
      );
    });
  });

  describe('rooms and amenities collections', () => {
    it('member cannot write rooms', async () => {
      await seedMemberDoc(MEMBER_UID);
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await assertFails(
        memberDb
          .collection('rooms')
          .doc('room-1')
          .set(validRoomCloudMap(), { merge: true }),
      );
      await assertFails(
        memberDb.collection('amenities').doc('am-1').set(validAmenityCloudMap()),
      );
    });

    it('admin can write rooms', async () => {
      const adminDb = testEnv.authenticatedContext(ADMIN_UID).firestore();
      await assertSucceeds(
        adminDb
          .collection('rooms')
          .doc('room-1')
          .set(validRoomCloudMap(), { merge: true }),
      );
      await assertSucceeds(
        adminDb
          .collection('amenities')
          .doc('am-1')
          .set(validAmenityCloudMap(), { merge: true }),
      );

      // Signed-in member can read rooms and amenities
      await seedMemberDoc(MEMBER_UID);
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const roomSnap = await assertSucceeds(
        memberDb.collection('rooms').doc('room-1').get(),
      );
      assert.equal(roomSnap.exists, true);
      await assertSucceeds(memberDb.collection('amenities').doc('am-1').get());

      // Member still cannot update or delete existing room
      await assertFails(
        memberDb.collection('rooms').doc('room-1').update({ capacity: 99 }),
      );
      await assertFails(memberDb.collection('rooms').doc('room-1').delete());
      await assertSucceeds(adminDb.collection('rooms').doc('room-1').delete());
    });

    it('signed-in user without user doc can read rooms but cannot write admin collections', async () => {
      const adminDb = testEnv.authenticatedContext(ADMIN_UID).firestore();
      await adminDb.collection('rooms').doc('room-1').set(validRoomCloudMap());

      const noDocDb = testEnv.authenticatedContext('user-no-doc').firestore();
      await assertSucceeds(noDocDb.collection('rooms').doc('room-1').get());
      await assertFails(
        noDocDb.collection('rooms').doc('room-2').set(validRoomCloudMap()),
      );
      await assertFails(
        noDocDb.collection('amenities').doc('am-2').set(validAmenityCloudMap()),
      );
      await assertFails(
        noDocDb.collection('notifications').doc('n-1').set({
          targetUserId: 'user-no-doc',
          title: 'Spoof',
          read: false,
        }),
      );
    });
  });

  describe('bookings collection', () => {
    it('allows member to create, update via transaction, cancel, and delete own booking', async () => {
      await seedMemberDoc(MEMBER_UID);
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const bookingRef = memberDb.collection('bookings').doc('b-own');

      // Create via transaction (createBookingWithConflictCheck / pushPendingChanges shape)
      await assertSucceeds(
        memberDb.runTransaction(async (txn) => {
          txn.set(bookingRef, validBookingCloudMap(MEMBER_UID), { merge: true });
        }),
      );

      // Update via transaction (updateBookingWithConflictCheck / retry pushPendingChanges shape)
      await assertSucceeds(
        memberDb.runTransaction(async (txn) => {
          txn.set(
            bookingRef,
            validBookingCloudMap(MEMBER_UID, {
              title: 'Updated Sync',
              syncStatus: 'synced',
            }),
            { merge: true },
          );
        }),
      );

      // Direct upsertBooking shape (set with merge)
      await assertSucceeds(
        bookingRef.set(
          validBookingCloudMap(MEMBER_UID, { title: 'Direct Upsert' }),
          { merge: true },
        ),
      );

      // Delete own booking (deleteBooking shape)
      await assertSucceeds(bookingRef.delete());
    });

    it('owner can create and update a booking with status confirmed', async () => {
      await seedMemberDoc(MEMBER_UID);
      const bookingRef = testEnv
        .authenticatedContext(MEMBER_UID)
        .firestore()
        .collection('bookings')
        .doc('b-confirmed');
      const confirmed = validBookingCloudMap(MEMBER_UID, { status: 'confirmed' });

      await assertSucceeds(bookingRef.set(confirmed, { merge: true }));
      await assertSucceeds(
        bookingRef.set({ ...confirmed, title: 'Edited' }, { merge: true }),
      );
    });

    it('deleting a missing booking is denied, so clients check it exists', async () => {
      await seedMemberDoc(MEMBER_UID);
      const bookingRef = testEnv
        .authenticatedContext(MEMBER_UID)
        .firestore()
        .collection('bookings')
        .doc('b-none');

      await assertFails(bookingRef.delete());
      await assertSucceeds(bookingRef.get());
    });

    it('owner can cancel own booking', async () => {
      await seedMemberDoc(MEMBER_UID);
      await testEnv.withSecurityRulesDisabled(async (context) => {
        await context
          .firestore()
          .collection('bookings')
          .doc('b-cancel')
          .set(validBookingCloudMap(MEMBER_UID));
      });

      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await assertSucceeds(
        memberDb.collection('bookings').doc('b-cancel').update({
          status: 'cancelled',
          updatedAt: new Date('2026-07-01T08:30:00.000Z'),
        }),
      );
    });

    it("member cannot overwrite another user's booking", async () => {
      await seedMemberDoc(MEMBER_UID);
      await seedMemberDoc(OTHER_UID);
      await testEnv.withSecurityRulesDisabled(async (context) => {
        await context
          .firestore()
          .collection('bookings')
          .doc('b-other')
          .set(validBookingCloudMap(OTHER_UID));
      });

      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      // Signed-in member can read bookings (needed for conflict checks)
      await assertSucceeds(memberDb.collection('bookings').doc('b-other').get());

      // Cannot overwrite, cancel, delete, or impersonate userId
      await assertFails(
        memberDb
          .collection('bookings')
          .doc('b-other')
          .set(validBookingCloudMap(OTHER_UID, { title: 'Hijacked' })),
      );
      await assertFails(
        memberDb
          .collection('bookings')
          .doc('b-other')
          .update({ status: 'cancelled' }),
      );
      await assertFails(memberDb.collection('bookings').doc('b-other').delete());
      await assertFails(
        memberDb
          .collection('bookings')
          .doc('b-impersonate')
          .set(validBookingCloudMap(OTHER_UID)),
      );
    });

    it('member cannot reassign userId on own booking, while admin can manage bookings', async () => {
      await seedMemberDoc(MEMBER_UID);
      await testEnv.withSecurityRulesDisabled(async (context) => {
        await context
          .firestore()
          .collection('bookings')
          .doc('b-1')
          .set(validBookingCloudMap(MEMBER_UID));
      });

      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await assertFails(
        memberDb.collection('bookings').doc('b-1').update({ userId: OTHER_UID }),
      );

      const adminDb = testEnv.authenticatedContext(ADMIN_UID).firestore();
      await assertSucceeds(
        adminDb.collection('bookings').doc('b-1').update({ status: 'confirmed' }),
      );
      await assertFails(
        adminDb.collection('bookings').doc('b-1').update({ userId: OTHER_UID }),
      );
      await assertSucceeds(adminDb.collection('bookings').doc('b-1').delete());
    });

    it('booking with start>=end denied', async () => {
      await seedMemberDoc(MEMBER_UID);
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const sameTime = new Date('2026-07-01T09:00:00.000Z');
      const earlier = new Date('2026-07-01T08:00:00.000Z');

      await assertFails(
        memberDb
          .collection('bookings')
          .doc('b-equal')
          .set(validBookingCloudMap(MEMBER_UID, { startTime: sameTime, endTime: sameTime })),
      );
      await assertFails(
        memberDb
          .collection('bookings')
          .doc('b-reversed')
          .set(validBookingCloudMap(MEMBER_UID, { startTime: sameTime, endTime: earlier })),
      );
    });
  });

  describe('notifications collection', () => {
    it('notifications: target can mark read only', async () => {
      await seedMemberDoc(MEMBER_UID);
      await seedMemberDoc(OTHER_UID);

      const adminDb = testEnv.authenticatedContext(ADMIN_UID).firestore();
      await assertSucceeds(
        adminDb.collection('notifications').doc('n-1').set({
          targetUserId: MEMBER_UID,
          title: 'Booking Confirmed',
          body: 'Room Alpha at 09:00',
          read: false,
          createdAt: new Date('2026-07-01T08:00:00.000Z'),
        }),
      );

      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const otherDb = testEnv.authenticatedContext(OTHER_UID).firestore();

      // Target can read and mark read / readAt (or read alone)
      await assertSucceeds(memberDb.collection('notifications').doc('n-1').get());
      await assertSucceeds(
        memberDb.collection('notifications').doc('n-1').update({ read: true }),
      );
      await assertSucceeds(
        memberDb.collection('notifications').doc('n-1').update({
          read: true,
          readAt: new Date('2026-07-01T08:05:00.000Z'),
        }),
      );

      // Target cannot modify other fields, create, or delete
      await assertFails(
        memberDb.collection('notifications').doc('n-1').update({
          read: true,
          title: 'Tampered',
        }),
      );
      await assertFails(
        memberDb.collection('notifications').doc('n-2').set({
          targetUserId: MEMBER_UID,
          title: 'Self-sent',
          read: false,
        }),
      );
      await assertFails(memberDb.collection('notifications').doc('n-1').delete());

      // Other member cannot read or update
      await assertFails(otherDb.collection('notifications').doc('n-1').get());
      await assertFails(
        otherDb.collection('notifications').doc('n-1').update({ read: true }),
      );

      // Admin can delete
      await assertSucceeds(adminDb.collection('notifications').doc('n-1').delete());
    });
  });

  describe('slotLocks and double-booking prevention', () => {
    function lockId(roomId, utcDate) {
      const pad = (n) => String(n).padStart(2, '0');
      return `${roomId}_${utcDate.getUTCFullYear()}${pad(utcDate.getUTCMonth() + 1)}${pad(utcDate.getUTCDate())}${pad(utcDate.getUTCHours())}${pad(utcDate.getUTCMinutes())}`;
    }

    function slotsFor(roomId, start, end) {
      const slots = [];
      for (let t = start.getTime(); t < end.getTime(); t += 15 * 60 * 1000) {
        const slotStart = new Date(t);
        slots.push({ id: lockId(roomId, slotStart), slotStart });
      }
      return slots;
    }

    async function bookWithLocks(db, bookingId, userId, roomId, start, end, status = 'confirmed') {
      const batch = db.batch();
      const bookingRef = db.collection('bookings').doc(bookingId);
      batch.set(
        bookingRef,
        validBookingCloudMap(userId, {
          roomId,
          startTime: start,
          endTime: end,
          status,
        }),
      );
      for (const slot of slotsFor(roomId, start, end)) {
        batch.set(db.collection('slotLocks').doc(slot.id), {
          bookingId,
          roomId,
          userId,
          slotStart: slot.slotStart,
          createdAt: new Date('2026-07-01T08:00:00.000Z'),
        });
      }
      return batch.commit();
    }

    it('double booking of one slot fails', async () => {
      await seedMemberDoc(MEMBER_UID);
      await seedMemberDoc(OTHER_UID);
      const start = new Date('2026-07-01T09:00:00.000Z');
      const end = new Date('2026-07-01T09:15:00.000Z');

      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await assertSucceeds(
        bookWithLocks(memberDb, 'b-slot-1', MEMBER_UID, 'room-alpha', start, end),
      );

      const otherDb = testEnv.authenticatedContext(OTHER_UID).firestore();
      await assertFails(
        bookWithLocks(otherDb, 'b-slot-2', OTHER_UID, 'room-alpha', start, end),
      );

      // Booking b-slot-2 must not be committed atomically when lock fails.
      const secondSnap = await otherDb.collection('bookings').doc('b-slot-2').get();
      assert.equal(secondSnap.exists, false);
    });

    it('overlapping multi-slot booking fails', async () => {
      await seedMemberDoc(MEMBER_UID);
      await seedMemberDoc(OTHER_UID);
      const start1 = new Date('2026-07-01T09:00:00.000Z');
      const end1 = new Date('2026-07-01T10:00:00.000Z');
      const start2 = new Date('2026-07-01T09:30:00.000Z');
      const end2 = new Date('2026-07-01T10:30:00.000Z');

      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await assertSucceeds(
        bookWithLocks(memberDb, 'b-multi-1', MEMBER_UID, 'room-alpha', start1, end1),
      );

      const otherDb = testEnv.authenticatedContext(OTHER_UID).firestore();
      await assertFails(
        bookWithLocks(otherDb, 'b-multi-2', OTHER_UID, 'room-alpha', start2, end2),
      );

      // Non-overlapping later slot lock 10:00 must not have been written.
      const trailingLock = await otherDb
        .collection('slotLocks')
        .doc('room-alpha_202607011000')
        .get();
      assert.equal(trailingLock.exists, false);
    });

    it('slot lock without matching booking fails and delete is owner or admin only', async () => {
      await seedMemberDoc(MEMBER_UID);
      await seedMemberDoc(OTHER_UID);
      const start = new Date('2026-07-01T11:00:00.000Z');
      const end = new Date('2026-07-01T11:15:00.000Z');

      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      // Orphan slot lock without booking fails
      await assertFails(
        memberDb.collection('slotLocks').doc('room-alpha_202607011100').set({
          bookingId: 'missing-booking',
          roomId: 'room-alpha',
          userId: MEMBER_UID,
          slotStart: start,
          createdAt: start,
        }),
      );

      await assertSucceeds(
        bookWithLocks(memberDb, 'b-own-lock', MEMBER_UID, 'room-alpha', start, end),
      );

      const otherDb = testEnv.authenticatedContext(OTHER_UID).firestore();
      await assertFails(
        otherDb.collection('slotLocks').doc('room-alpha_202607011100').delete(),
      );
      await assertSucceeds(
        memberDb.collection('slotLocks').doc('room-alpha_202607011100').delete(),
      );
    });
  });

  describe('confirmation mode, transitions, settings and deactivation', () => {
    it("owner can't self-confirm in approval mode; admin can", async () => {
      await seedMemberDoc(MEMBER_UID);
      const adminDb = testEnv.authenticatedContext(ADMIN_UID).firestore();
      await assertSucceeds(
        adminDb.collection('settings').doc('app').set({
          confirmationMode: 'approval',
          slotSizeMinutes: 15,
        }),
      );

      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      // Cannot create directly as confirmed in approval mode
      await assertFails(
        memberDb
          .collection('bookings')
          .doc('b-self-conf')
          .set(validBookingCloudMap(MEMBER_UID, { status: 'confirmed' })),
      );

      // Can create as pending
      await assertSucceeds(
        memberDb
          .collection('bookings')
          .doc('b-approval')
          .set(
            validBookingCloudMap(MEMBER_UID, {
              status: 'pending',
              // In progress now, so the check-in below is inside its window.
              startTime: new Date(Date.now() - 5 * 60 * 1000),
              endTime: new Date(Date.now() + 55 * 60 * 1000),
            }),
          ),
      );

      // Owner cannot self-confirm or reject
      await assertFails(
        memberDb
          .collection('bookings')
          .doc('b-approval')
          .update({ status: 'confirmed' }),
      );
      await assertFails(
        memberDb
          .collection('bookings')
          .doc('b-approval')
          .update({ status: 'rejected' }),
      );

      // Admin can confirm
      await assertSucceeds(
        adminDb
          .collection('bookings')
          .doc('b-approval')
          .update({ status: 'confirmed' }),
      );

      // Owner can check in and later cancel
      await assertSucceeds(
        memberDb
          .collection('bookings')
          .doc('b-approval')
          .update({ checkedIn: true }),
      );
      await assertSucceeds(
        memberDb
          .collection('bookings')
          .doc('b-approval')
          .update({ status: 'cancelled' }),
      );

      // Terminal cancelled booking cannot be reopened
      await assertFails(
        memberDb
          .collection('bookings')
          .doc('b-approval')
          .update({ status: 'confirmed' }),
      );
    });

    it("non-admin can't change role or settings", async () => {
      await seedMemberDoc(MEMBER_UID);
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();

      await assertFails(
        memberDb.collection('settings').doc('app').set({
          confirmationMode: 'auto_confirm_only',
        }),
      );
      await assertFails(
        memberDb.collection('users').doc(MEMBER_UID).update({ role: 'admin' }),
      );

      const adminDb = testEnv.authenticatedContext(ADMIN_UID).firestore();
      await assertSucceeds(
        adminDb.collection('settings').doc('app').set({
          confirmationMode: 'auto_confirm_checkin',
        }),
      );
      await assertSucceeds(memberDb.collection('settings').doc('app').get());
    });

    it("deactivated user can't book", async () => {
      await seedMemberDoc(MEMBER_UID, { isActive: false });
      await seedMemberDoc(OTHER_UID, { active: false });

      await testEnv.withSecurityRulesDisabled(async (context) => {
        await context
          .firestore()
          .collection('bookings')
          .doc('b-existing-deact')
          .set(validBookingCloudMap(MEMBER_UID));
      });

      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await assertFails(
        memberDb
          .collection('bookings')
          .doc('b-deact-create')
          .set(validBookingCloudMap(MEMBER_UID)),
      );
      await assertFails(
        memberDb
          .collection('bookings')
          .doc('b-existing-deact')
          .update({ title: 'Should fail' }),
      );

      const otherDb = testEnv.authenticatedContext(OTHER_UID).firestore();
      await assertFails(
        otherDb
          .collection('bookings')
          .doc('b-deact-other')
          .set(validBookingCloudMap(OTHER_UID)),
      );
    });

    it('deactivated admin cannot write settings, rooms or users', async () => {
      const DEACT_ADMIN = 'user-admin-deact';
      await testEnv.withSecurityRulesDisabled(async (context) => {
        await context.firestore().collection('users').doc(DEACT_ADMIN).set({
          fullName: 'Deactivated Admin',
          email: 'deact-admin@example.com',
          employeeId: 'EMP-0002',
          department: 'IT',
          role: 'admin',
          isActive: false,
        });
      });
      await seedMemberDoc(MEMBER_UID);
      const deactDb = testEnv.authenticatedContext(DEACT_ADMIN).firestore();

      await assertFails(
        deactDb.collection('settings').doc('app').set({
          confirmationMode: 'approval',
        }),
      );
      await assertFails(
        deactDb.collection('rooms').doc('room-new').set(validRoomCloudMap()),
      );
      await assertFails(
        deactDb.collection('users').doc(MEMBER_UID).update({ role: 'admin' }),
      );
    });

    it('deactivated owner cannot delete booking', async () => {
      await seedMemberDoc(MEMBER_UID, { isActive: false });
      await testEnv.withSecurityRulesDisabled(async (context) => {
        await context
          .firestore()
          .collection('bookings')
          .doc('b-deact-del')
          .set(validBookingCloudMap(MEMBER_UID, { status: 'confirmed' }));
      });
      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await assertFails(memberDb.collection('bookings').doc('b-deact-del').delete());
    });

    it('owner cannot delete a noShow booking, but can delete confirmed; admin can delete noShow', async () => {
      await seedMemberDoc(MEMBER_UID);
      await testEnv.withSecurityRulesDisabled(async (context) => {
        const db = context.firestore();
        await db
          .collection('bookings')
          .doc('b-noshow-del')
          .set(validBookingCloudMap(MEMBER_UID, { status: 'noShow' }));
        await db
          .collection('bookings')
          .doc('b-conf-del')
          .set(validBookingCloudMap(MEMBER_UID, { status: 'confirmed' }));
      });

      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      const adminDb = testEnv.authenticatedContext(ADMIN_UID).firestore();

      await assertFails(memberDb.collection('bookings').doc('b-noshow-del').delete());
      await assertSucceeds(memberDb.collection('bookings').doc('b-conf-del').delete());
      await assertSucceeds(adminDb.collection('bookings').doc('b-noshow-del').delete());
    });

    it('early check-in denied, in-window check-in allowed', async () => {
      await seedMemberDoc(MEMBER_UID);
      const now = Date.now();
      const futureStart = new Date(now + 60 * 60 * 1000);
      const futureEnd = new Date(now + 120 * 60 * 1000);
      const windowStart = new Date(now - 5 * 60 * 1000);
      const windowEnd = new Date(now + 55 * 60 * 1000);

      await testEnv.withSecurityRulesDisabled(async (context) => {
        const db = context.firestore();
        await db.collection('bookings').doc('b-early-ci').set(
          validBookingCloudMap(MEMBER_UID, {
            status: 'confirmed',
            startTime: futureStart,
            endTime: futureEnd,
          }),
        );
        await db.collection('bookings').doc('b-window-ci').set(
          validBookingCloudMap(MEMBER_UID, {
            status: 'confirmed',
            startTime: windowStart,
            endTime: windowEnd,
          }),
        );
      });

      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await assertFails(
        memberDb.collection('bookings').doc('b-early-ci').update({ checkedIn: true }),
      );
      await assertSucceeds(
        memberDb.collection('bookings').doc('b-window-ci').update({ checkedIn: true }),
      );
    });

    it('complete before end denied, after end allowed; noShow before start denied, after start allowed', async () => {
      await seedMemberDoc(MEMBER_UID);
      const now = Date.now();
      const futureStart = new Date(now + 60 * 60 * 1000);
      const futureEnd = new Date(now + 120 * 60 * 1000);
      const pastStart = new Date(now - 120 * 60 * 1000);
      const pastEnd = new Date(now - 60 * 60 * 1000);

      await testEnv.withSecurityRulesDisabled(async (context) => {
        const db = context.firestore();
        await db.collection('bookings').doc('b-future').set(
          validBookingCloudMap(MEMBER_UID, {
            status: 'confirmed',
            startTime: futureStart,
            endTime: futureEnd,
          }),
        );
        await db.collection('bookings').doc('b-past-complete').set(
          validBookingCloudMap(MEMBER_UID, {
            status: 'confirmed',
            startTime: pastStart,
            endTime: pastEnd,
          }),
        );
        await db.collection('bookings').doc('b-past-noshow').set(
          validBookingCloudMap(MEMBER_UID, {
            status: 'confirmed',
            startTime: pastStart,
            endTime: pastEnd,
          }),
        );
      });

      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      await assertFails(
        memberDb.collection('bookings').doc('b-future').update({ status: 'completed' }),
      );
      await assertFails(
        memberDb.collection('bookings').doc('b-future').update({ status: 'noShow' }),
      );
      await assertSucceeds(
        memberDb.collection('bookings').doc('b-past-complete').update({ status: 'completed' }),
      );
      await assertSucceeds(
        memberDb.collection('bookings').doc('b-past-noshow').update({ status: 'noShow' }),
      );
    });

    it('approval mode move requires pending, title edit stays confirmed; auto mode move stays confirmed', async () => {
      await seedMemberDoc(MEMBER_UID);
      const now = Date.now();
      const start = new Date(now + 60 * 60 * 1000);
      const end = new Date(now + 120 * 60 * 1000);

      await testEnv.withSecurityRulesDisabled(async (context) => {
        const db = context.firestore();
        await db.collection('settings').doc('app').set({
          confirmationMode: 'approval',
        });
        await db.collection('bookings').doc('b-app-edit').set(
          validBookingCloudMap(MEMBER_UID, {
            status: 'confirmed',
            startTime: start,
            endTime: end,
          }),
        );
        await db.collection('bookings').doc('b-auto-edit').set(
          validBookingCloudMap(MEMBER_UID, {
            status: 'confirmed',
            startTime: start,
            endTime: end,
          }),
        );
      });

      const memberDb = testEnv.authenticatedContext(MEMBER_UID).firestore();
      // Approval mode: move without pending denied
      await assertFails(
        memberDb.collection('bookings').doc('b-app-edit').update({
          roomId: 'room-beta',
          status: 'confirmed',
        }),
      );
      // Approval mode: title-only edit staying confirmed allowed
      await assertSucceeds(
        memberDb.collection('bookings').doc('b-app-edit').update({
          title: 'Updated Title',
          status: 'confirmed',
        }),
      );
      // Approval mode: move with pending allowed
      await assertSucceeds(
        memberDb.collection('bookings').doc('b-app-edit').update({
          roomId: 'room-beta',
          status: 'pending',
        }),
      );

      // Auto mode: move staying confirmed allowed
      await testEnv.withSecurityRulesDisabled(async (context) => {
        await context.firestore().collection('settings').doc('app').set({
          confirmationMode: 'auto_confirm_checkin',
        });
      });
      await assertSucceeds(
        memberDb.collection('bookings').doc('b-auto-edit').update({
          roomId: 'room-beta',
          status: 'confirmed',
        }),
      );
    });
  });
});

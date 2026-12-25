const SITE_OFFSET_MS = 19800000; // UTC+05:30
const SLOT_MS = 900000; // 15 minutes
const SLOTS_PER_DAY = 96;

function toMillis(v) {
  if (typeof v === 'number') return v;
  if (v instanceof Date) return v.getTime();
  if (v && typeof v.toMillis === 'function') return v.toMillis();
  throw new Error(`Unsupported timestamp value: ${v}`);
}

export function slotFields(start, end) {
  const first = Math.floor((toMillis(start) + SITE_OFFSET_MS) / SLOT_MS);
  const endSlot = Math.floor((toMillis(end) + SITE_OFFSET_MS + SLOT_MS - 1) / SLOT_MS);
  const day = Math.floor(first / SLOTS_PER_DAY);
  const lo = first % SLOTS_PER_DAY;
  const hi = lo + endSlot - first;
  const slots = [];
  for (let i = lo; i < hi; i += 1) {
    slots.push(i);
  }
  return { day, slots };
}

export function bookingData(userId, overrides = {}) {
  const start = overrides.startTime ?? new Date('2026-07-01T09:00:00.000Z');
  const end = overrides.endTime ?? new Date('2026-07-01T10:00:00.000Z');
  const derived = slotFields(start, end);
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
    ...derived,
    ...overrides,
  };
}

function heldSlots(b) {
  if (!b) return [];
  const status = b.status ?? 'pending';
  return status === 'pending' || status === 'confirmed' ? (b.slots ?? []) : [];
}

function sameSlotSet(a, b) {
  if (a.length !== b.length) return false;
  const setB = new Set(b);
  return a.every((s) => setB.has(s));
}

export async function writeBooking(db, id, data) {
  const bookingRef = db.collection('bookings').doc(id);
  const oldSnap = await bookingRef.get();
  const oldData = oldSnap.exists ? oldSnap.data() : null;

  const oldHeld = heldSlots(oldData);
  const newHeld = heldSlots(data);

  const changes = new Map();
  const addChange = (roomId, day, remove, add) => {
    const key = `${roomId}\0${day}`;
    const entry = changes.get(key) ?? { roomId, day, remove: [], add: [] };
    entry.remove.push(...remove);
    entry.add.push(...add);
    changes.set(key, entry);
  };

  if (oldData && oldHeld.length > 0) {
    addChange(oldData.roomId, oldData.day, oldHeld, []);
  }
  if (data && newHeld.length > 0) {
    addChange(data.roomId, data.day, [], newHeld);
  }

  const batch = db.batch();
  for (const { roomId, day, remove, add } of changes.values()) {
    if (sameSlotSet(remove, add)) continue;
    const dayRef = db.collection('rooms').doc(roomId).collection('days').doc(String(day));
    const daySnap = await dayRef.get();
    const current = daySnap.exists ? (daySnap.data().taken ?? []) : [];
    const removeSet = new Set(remove);
    const nextSet = new Set(current.filter((s) => !removeSet.has(s)));
    for (const s of add) nextSet.add(s);
    const nextTaken = Array.from(nextSet).sort((a, b) => a - b);
    batch.set(dayRef, { taken: nextTaken, lastBooking: id });
  }

  if (data === null) {
    batch.delete(bookingRef);
  } else {
    batch.set(bookingRef, data);
  }
  await batch.commit();
}

export async function seedBooking(testEnv, id, data) {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await writeBooking(context.firestore(), id, data);
  });
}

/**
 * Returns { startTime, endTime } in-day at UTC+05:30 containing `now`.
 */
export function inDayWindowContainingNow(nowMs = Date.now()) {
  const siteMs = nowMs + SITE_OFFSET_MS;
  const dayStartSiteMs = Math.floor(siteMs / (SLOTS_PER_DAY * SLOT_MS)) * SLOTS_PER_DAY * SLOT_MS;
  const dayEndSiteMs = dayStartSiteMs + SLOTS_PER_DAY * SLOT_MS;
  let startSiteMs = Math.floor((siteMs - 5 * 60000) / SLOT_MS) * SLOT_MS;
  if (startSiteMs < dayStartSiteMs) startSiteMs = dayStartSiteMs;
  let endSiteMs = startSiteMs + 60 * 60000;
  if (endSiteMs > dayEndSiteMs) {
    endSiteMs = dayEndSiteMs;
    startSiteMs = endSiteMs - 60 * 60000;
  }
  return {
    startTime: new Date(startSiteMs - SITE_OFFSET_MS),
    endTime: new Date(endSiteMs - SITE_OFFSET_MS),
  };
}

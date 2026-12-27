import type { Pool } from 'pg';
import type { AuthUser } from '../auth/guard.js';
import type { Clock } from '../clock.js';
import { ApiError } from '../errors.js';
import { buildPage, decodeCursor, type PageResult } from '../pagination.js';
import { getSettings } from '../settings/repository.js';
import { sanitizeTextField } from '../text.js';
import {
  type Booking,
  type BookingRow,
  type BookingStatus,
  deleteBooking,
  getBookingById,
  getBookingByIdForUpdate,
  insertBookingIgnoreConflict,
  type ListBookingsFilter,
  listBookings,
  lockRoomForNoKeyUpdate,
  toBooking,
  updateBooking,
  withBookingTx,
} from './repository.js';
import { validateBookingTime } from './rules.js';

const MAX_RANGE_MS = 100 * 86_400_000;
const CHECK_IN_EARLY_MS = 15 * 60_000;
const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export interface ListBookingsInput {
  from?: string;
  to?: string;
  roomId?: string;
  status?: BookingStatus;
  mine?: boolean;
  cursor?: string;
  limit?: number;
}

export interface PutBookingInput {
  roomId: string;
  startTime: string;
  endTime: string;
  title?: string | null;
  notes?: string | null;
}

export interface PatchBookingInput {
  roomId?: string;
  startTime?: string;
  endTime?: string;
  title?: string | null;
  notes?: string | null;
}

const PG_TIMESTAMPTZ_TEXT_PATTERN =
  /^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2}):(\d{2})(?:\.\d{1,6})?([+-]\d{2}(?::\d{2})?)$/;

function isValidPgTimestampText(value: string): boolean {
  const match = PG_TIMESTAMPTZ_TEXT_PATTERN.exec(value);
  if (!match) {
    return false;
  }
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const hour = Number(match[4]);
  const minute = Number(match[5]);
  const second = Number(match[6]);
  if (
    month < 1 ||
    month > 12 ||
    day < 1 ||
    day > 31 ||
    hour > 23 ||
    minute > 59 ||
    second > 59
  ) {
    return false;
  }
  const d = new Date(Date.UTC(year, month - 1, day));
  return (
    d.getUTCFullYear() === year &&
    d.getUTCMonth() === month - 1 &&
    d.getUTCDate() === day
  );
}

function parseIsoDate(raw: string, field: string): Date {
  const d = new Date(raw);
  if (Number.isNaN(d.getTime())) {
    throw new ApiError(400, 'invalid_request', `Invalid ${field}`);
  }
  return d;
}

function sanitizeOptionalText(
  value: string | null | undefined,
  field: string,
  maxLength: number,
  allowNewlines: boolean,
): string | null {
  if (value === undefined || value === null) {
    return null;
  }
  return sanitizeTextField(value, field, maxLength, {
    allowEmpty: true,
    allowNewlines,
  });
}

function samePutPayload(
  existing: BookingRow,
  userId: string,
  roomId: string,
  startAt: Date,
  endAt: Date,
  title: string | null,
  notes: string | null,
): boolean {
  return (
    existing.userId === userId &&
    existing.roomId === roomId &&
    existing.startAt.getTime() === startAt.getTime() &&
    existing.endAt.getTime() === endAt.getTime() &&
    existing.title === title &&
    existing.notes === notes
  );
}

export class BookingsService {
  constructor(
    private readonly pool: Pool,
    private readonly clock: Clock,
  ) {}

  async list(
    viewer: AuthUser,
    input: ListBookingsInput,
  ): Promise<PageResult<Booking>> {
    const mine = input.mine === true;
    const hasFrom = input.from !== undefined;
    const hasTo = input.to !== undefined;

    if (!mine && (!hasFrom || !hasTo)) {
      throw new ApiError(
        400,
        'invalid_request',
        'from and to are required unless mine=true',
      );
    }
    if (hasFrom !== hasTo) {
      throw new ApiError(
        400,
        'invalid_request',
        'from and to must be provided together',
      );
    }

    let fromDate: Date | undefined;
    let toDate: Date | undefined;
    if (input.from !== undefined && input.to !== undefined) {
      fromDate = parseIsoDate(input.from, 'from');
      toDate = parseIsoDate(input.to, 'to');
      const span = toDate.getTime() - fromDate.getTime();
      if (span <= 0 || span > MAX_RANGE_MS) {
        throw new ApiError(
          400,
          'invalid_request',
          'Invalid date range (must be positive and at most 100 days)',
        );
      }
    }

    let cursor: { key: string; id: string } | undefined;
    if (input.cursor !== undefined) {
      cursor = decodeCursor(input.cursor, UUID_PATTERN);
      if (!isValidPgTimestampText(cursor.key)) {
        throw new ApiError(400, 'invalid_request', 'Invalid cursor');
      }
    }

    const limit = input.limit ?? 50;
    const filter: ListBookingsFilter = {
      limit,
      ...(fromDate !== undefined ? { from: fromDate } : {}),
      ...(toDate !== undefined ? { to: toDate } : {}),
      ...(input.roomId !== undefined ? { roomId: input.roomId } : {}),
      ...(input.status !== undefined ? { status: input.status } : {}),
      ...(mine ? { userId: viewer.id } : {}),
      ...(cursor !== undefined ? { cursor } : {}),
    };

    const rows = await listBookings(this.pool, filter);
    const page = buildPage(rows, limit, (row) => ({
      key: row.startAtText,
      id: row.id,
    }));

    return {
      items: page.items.map((row) => toBooking(row, viewer)),
      nextCursor: page.nextCursor,
    };
  }

  async getById(viewer: AuthUser, id: string): Promise<Booking> {
    const row = await getBookingById(this.pool, id);
    if (!row) {
      throw new ApiError(404, 'not_found', 'Booking not found');
    }
    return toBooking(row, viewer);
  }

  async put(
    viewer: AuthUser,
    id: string,
    input: PutBookingInput,
  ): Promise<{ booking: Booking; created: boolean }> {
    const startAt = parseIsoDate(input.startTime, 'startTime');
    const endAt = parseIsoDate(input.endTime, 'endTime');
    const title = sanitizeOptionalText(input.title, 'title', 120, false);
    const notes = sanitizeOptionalText(input.notes, 'notes', 2000, true);
    const now = this.clock();

    try {
      return await withBookingTx(this.pool, async (client) => {
        const existing = await getBookingById(client, id);
        if (existing) {
          if (
            samePutPayload(
              existing,
              viewer.id,
              input.roomId,
              startAt,
              endAt,
              title,
              notes,
            )
          ) {
            return { booking: toBooking(existing, viewer), created: false };
          }
          throw new ApiError(409, 'id_taken', 'Booking ID already taken');
        }

        const room = await lockRoomForNoKeyUpdate(client, input.roomId);
        if (!room) {
          throw new ApiError(404, 'not_found', 'Room not found');
        }
        if (!room.isActive) {
          throw new ApiError(422, 'room_inactive', 'Room is inactive');
        }

        const settings = await getSettings(client);
        const held = validateBookingTime(startAt, endAt, settings, now);
        const status: BookingStatus =
          settings.confirmationMode === 'approval' ? 'pending' : 'confirmed';

        const inserted = await insertBookingIgnoreConflict(client, {
          id,
          roomId: input.roomId,
          userId: viewer.id,
          startAt,
          endAt,
          heldFrom: held.heldFrom,
          heldTo: held.heldTo,
          status,
          title,
          notes,
          now,
        });

        if (!inserted) {
          const raced = await getBookingById(client, id);
          if (
            raced &&
            samePutPayload(
              raced,
              viewer.id,
              input.roomId,
              startAt,
              endAt,
              title,
              notes,
            )
          ) {
            return { booking: toBooking(raced, viewer), created: false };
          }
          throw new ApiError(409, 'id_taken', 'Booking ID already taken');
        }

        return { booking: toBooking(inserted, viewer), created: true };
      });
    } catch (err) {
      if (err instanceof ApiError && err.code === 'room_taken') {
        const raced = await getBookingById(this.pool, id);
        if (
          raced &&
          samePutPayload(
            raced,
            viewer.id,
            input.roomId,
            startAt,
            endAt,
            title,
            notes,
          )
        ) {
          return { booking: toBooking(raced, viewer), created: false };
        }
      }
      throw err;
    }
  }

  async patch(
    viewer: AuthUser,
    id: string,
    input: PatchBookingInput,
  ): Promise<Booking> {
    const now = this.clock();

    return withBookingTx(this.pool, async (client) => {
      const initial = await getBookingById(client, id);
      if (!initial) {
        throw new ApiError(404, 'not_found', 'Booking not found');
      }
      if (viewer.role !== 'admin' && initial.userId !== viewer.id) {
        throw new ApiError(403, 'forbidden', 'Forbidden');
      }

      const targetRoomId = input.roomId ?? initial.roomId;
      const newStartAt =
        input.startTime !== undefined
          ? parseIsoDate(input.startTime, 'startTime')
          : initial.startAt;
      const newEndAt =
        input.endTime !== undefined
          ? parseIsoDate(input.endTime, 'endTime')
          : initial.endAt;
      const newTitle =
        input.title !== undefined
          ? sanitizeOptionalText(input.title, 'title', 120, false)
          : initial.title;
      const newNotes =
        input.notes !== undefined
          ? sanitizeOptionalText(input.notes, 'notes', 2000, true)
          : initial.notes;

      const needsRoomLock =
        targetRoomId !== initial.roomId ||
        newStartAt.getTime() !== initial.startAt.getTime() ||
        newEndAt.getTime() !== initial.endAt.getTime();

      if (needsRoomLock) {
        const room = await lockRoomForNoKeyUpdate(client, targetRoomId);
        if (!room) {
          throw new ApiError(404, 'not_found', 'Room not found');
        }
        if (!room.isActive) {
          throw new ApiError(422, 'room_inactive', 'Room is inactive');
        }
      }

      const booking = await getBookingByIdForUpdate(client, id);
      if (!booking) {
        throw new ApiError(404, 'not_found', 'Booking not found');
      }
      if (viewer.role !== 'admin' && booking.userId !== viewer.id) {
        throw new ApiError(403, 'forbidden', 'Forbidden');
      }
      if (
        needsRoomLock &&
        input.roomId === undefined &&
        booking.roomId !== initial.roomId
      ) {
        // Room changed concurrently before we locked the booking; retry with new room.
        throw Object.assign(new Error('Booking room changed concurrently'), {
          code: '40001',
        });
      }
      if (booking.status !== 'pending' && booking.status !== 'confirmed') {
        throw new ApiError(
          409,
          'invalid_transition',
          'Cannot modify a finished booking',
        );
      }

      const newRoomId = input.roomId ?? booking.roomId;
      const isMove =
        newRoomId !== booking.roomId ||
        newStartAt.getTime() !== booking.startAt.getTime() ||
        newEndAt.getTime() !== booking.endAt.getTime();

      if (!isMove && newTitle === booking.title && newNotes === booking.notes) {
        return toBooking(booking, viewer);
      }

      let heldFrom = booking.heldFrom;
      let heldTo = booking.heldTo;
      let newStatus = booking.status;

      if (isMove) {
        if (booking.checkedIn) {
          throw new ApiError(
            409,
            'invalid_transition',
            'Cannot move a checked-in booking',
          );
        }

        const settings = await getSettings(client);
        const held = validateBookingTime(
          newStartAt,
          newEndAt,
          settings,
          now,
          booking.startAt,
        );
        heldFrom = held.heldFrom;
        heldTo = held.heldTo;

        if (
          settings.confirmationMode === 'approval' &&
          booking.status === 'confirmed' &&
          viewer.role !== 'admin'
        ) {
          newStatus = 'pending';
        }
      }

      const updated = await updateBooking(client, {
        id: booking.id,
        roomId: newRoomId,
        startAt: newStartAt,
        endAt: newEndAt,
        heldFrom,
        heldTo,
        status: newStatus,
        title: newTitle,
        notes: newNotes,
        checkedIn: booking.checkedIn,
        now,
      });

      return toBooking(updated, viewer);
    });
  }

  async cancel(viewer: AuthUser, id: string): Promise<Booking> {
    const now = this.clock();

    return withBookingTx(this.pool, async (client) => {
      const booking = await getBookingByIdForUpdate(client, id);
      if (!booking) {
        throw new ApiError(404, 'not_found', 'Booking not found');
      }
      if (viewer.role !== 'admin' && booking.userId !== viewer.id) {
        throw new ApiError(403, 'forbidden', 'Forbidden');
      }
      if (booking.status === 'cancelled') {
        return toBooking(booking, viewer);
      }
      if (booking.status !== 'pending' && booking.status !== 'confirmed') {
        throw new ApiError(
          409,
          'invalid_transition',
          'Cannot cancel a finished booking',
        );
      }

      const updated = await updateBooking(client, {
        id: booking.id,
        roomId: booking.roomId,
        startAt: booking.startAt,
        endAt: booking.endAt,
        heldFrom: booking.heldFrom,
        heldTo: booking.heldTo,
        status: 'cancelled',
        title: booking.title,
        notes: booking.notes,
        checkedIn: booking.checkedIn,
        now,
      });

      return toBooking(updated, viewer);
    });
  }

  async checkIn(viewer: AuthUser, id: string): Promise<Booking> {
    const now = this.clock();

    return withBookingTx(this.pool, async (client) => {
      const booking = await getBookingByIdForUpdate(client, id);
      if (!booking) {
        throw new ApiError(404, 'not_found', 'Booking not found');
      }
      if (booking.userId !== viewer.id) {
        throw new ApiError(403, 'forbidden', 'Only the owner can check in');
      }
      if (booking.checkedIn) {
        return toBooking(booking, viewer);
      }
      if (booking.status !== 'confirmed') {
        throw new ApiError(
          409,
          'invalid_transition',
          'Only confirmed bookings can be checked in',
        );
      }

      const settings = await getSettings(client);
      const nowMs = now.getTime();
      const startMs = booking.startAt.getTime();
      const endMs = booking.endAt.getTime();
      const windowStart = startMs - CHECK_IN_EARLY_MS;
      const windowEnd = Math.min(
        endMs,
        startMs + settings.checkInWindowMinutes * 60_000,
      );

      if (nowMs < windowStart || nowMs > windowEnd) {
        throw new ApiError(
          422,
          'check_in_closed',
          'Check-in window is not open',
        );
      }

      const updated = await updateBooking(client, {
        id: booking.id,
        roomId: booking.roomId,
        startAt: booking.startAt,
        endAt: booking.endAt,
        heldFrom: booking.heldFrom,
        heldTo: booking.heldTo,
        status: booking.status,
        title: booking.title,
        notes: booking.notes,
        checkedIn: true,
        now,
      });

      return toBooking(updated, viewer);
    });
  }

  async approve(viewer: AuthUser, id: string): Promise<Booking> {
    return this.decide(viewer, id, 'confirmed');
  }

  async reject(viewer: AuthUser, id: string): Promise<Booking> {
    return this.decide(viewer, id, 'rejected');
  }

  private async decide(
    viewer: AuthUser,
    id: string,
    targetStatus: 'confirmed' | 'rejected',
  ): Promise<Booking> {
    const now = this.clock();

    return withBookingTx(this.pool, async (client) => {
      const booking = await getBookingByIdForUpdate(client, id);
      if (!booking) {
        throw new ApiError(404, 'not_found', 'Booking not found');
      }
      if (booking.status === targetStatus) {
        return toBooking(booking, viewer);
      }
      if (booking.status !== 'pending') {
        throw new ApiError(
          409,
          'invalid_transition',
          'Only pending bookings can be approved or rejected',
        );
      }

      const updated = await updateBooking(client, {
        id: booking.id,
        roomId: booking.roomId,
        startAt: booking.startAt,
        endAt: booking.endAt,
        heldFrom: booking.heldFrom,
        heldTo: booking.heldTo,
        status: targetStatus,
        title: booking.title,
        notes: booking.notes,
        checkedIn: booking.checkedIn,
        now,
      });

      return toBooking(updated, viewer);
    });
  }

  async delete(viewer: AuthUser, id: string): Promise<void> {
    await withBookingTx(this.pool, async (client) => {
      const booking = await getBookingByIdForUpdate(client, id);
      if (!booking) {
        return;
      }
      if (viewer.role !== 'admin' && booking.userId !== viewer.id) {
        throw new ApiError(403, 'forbidden', 'Forbidden');
      }
      if (
        viewer.role !== 'admin' &&
        booking.status !== 'pending' &&
        booking.status !== 'confirmed'
      ) {
        throw new ApiError(
          409,
          'invalid_transition',
          'Owners can delete live bookings only',
        );
      }
      await deleteBooking(client, id);
    });
  }
}

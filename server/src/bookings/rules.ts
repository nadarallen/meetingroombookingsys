import { ApiError } from '../errors.js';
import type { Settings } from '../settings/repository.js';

export const SLOT_MINUTES = 15;
export const SLOT_MS = SLOT_MINUTES * 60_000;
export const SLOTS_PER_DAY = 96;
const DAY_MS = 86_400_000;
const PAST_GRACE_MS = 5 * 60_000;

export interface HeldRange {
  heldFrom: Date;
  heldTo: Date;
}

/**
 * Validate booking start/end times against site settings and return the
 * outward-rounded 15-minute held range. All arithmetic uses epoch milliseconds
 * with the configured site UTC offset, never the host's local timezone.
 */
export function validateBookingTime(
  start: Date,
  end: Date,
  settings: Pick<
    Settings,
    | 'businessStartHour'
    | 'businessEndHour'
    | 'maxBookingMinutes'
    | 'bookingHorizonDays'
    | 'siteUtcOffsetMinutes'
  >,
  now: Date,
  oldStart?: Date,
): HeldRange {
  const startMs = start.getTime();
  const endMs = end.getTime();
  const nowMs = now.getTime();

  if (
    !Number.isFinite(startMs) ||
    !Number.isFinite(endMs) ||
    endMs <= startMs
  ) {
    throw new ApiError(
      400,
      'invalid_request',
      'End time must be after start time',
    );
  }

  const startUnchanged =
    oldStart !== undefined && startMs === oldStart.getTime();
  if (!startUnchanged && startMs < nowMs - PAST_GRACE_MS) {
    throw new ApiError(
      422,
      'start_in_past',
      'Start time cannot be in the past',
    );
  }

  const offsetMs = settings.siteUtcOffsetMinutes * 60_000;
  const startSiteMs = startMs + offsetMs;
  const endSiteMs = endMs + offsetMs;

  const firstSlot = Math.floor(startSiteMs / SLOT_MS);
  const endSlot = Math.ceil(endSiteMs / SLOT_MS);
  const day = Math.floor(firstSlot / SLOTS_PER_DAY);
  const lo = ((firstSlot % SLOTS_PER_DAY) + SLOTS_PER_DAY) % SLOTS_PER_DAY;
  const hi = lo + (endSlot - firstSlot);

  if (hi > SLOTS_PER_DAY) {
    throw new ApiError(
      422,
      'crosses_midnight',
      'A booking must end by site midnight',
    );
  }

  const dayStartSiteMs = day * DAY_MS + settings.businessStartHour * 3_600_000;
  const dayEndSiteMs = day * DAY_MS + settings.businessEndHour * 3_600_000;

  if (startSiteMs < dayStartSiteMs || endSiteMs > dayEndSiteMs) {
    throw new ApiError(
      422,
      'outside_hours',
      'Bookings must be within business hours',
    );
  }

  const maxSlots = Math.floor((settings.maxBookingMinutes + 14) / SLOT_MINUTES);
  if (
    endMs - startMs > settings.maxBookingMinutes * 60_000 ||
    endSlot - firstSlot > maxSlots
  ) {
    throw new ApiError(
      422,
      'too_long',
      'Booking exceeds maximum allowed duration',
    );
  }

  const horizonEndMs = nowMs + settings.bookingHorizonDays * DAY_MS;
  if (startMs > horizonEndMs) {
    throw new ApiError(422, 'too_far_ahead', 'Booking is too far in advance');
  }

  return {
    heldFrom: new Date(firstSlot * SLOT_MS - offsetMs),
    heldTo: new Date(endSlot * SLOT_MS - offsetMs),
  };
}

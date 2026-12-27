import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { validateBookingTime } from '../../src/bookings/rules.js';
import { ApiError } from '../../src/errors.js';

const BASE_SETTINGS = {
  businessStartHour: 8,
  businessEndHour: 20,
  maxBookingMinutes: 120,
  bookingHorizonDays: 30,
  siteUtcOffsetMinutes: 330,
};

describe('validateBookingTime', () => {
  const originalTz = process.env.TZ;

  beforeEach(() => {
    process.env.TZ = 'America/New_York';
  });

  afterEach(() => {
    if (originalTz === undefined) {
      delete process.env.TZ;
    } else {
      process.env.TZ = originalTz;
    }
  });

  it.each([
    {
      name: 'UTC+05:30 (330) valid slot with outward rounding',
      offset: 330,
      // 2026-01-15 09:05..09:50 site time => 03:35..04:20 UTC
      // held: 09:00..10:00 site time => 03:30..04:30 UTC
      start: '2026-01-15T03:35:00.000Z',
      end: '2026-01-15T04:20:00.000Z',
      now: '2026-01-15T03:00:00.000Z',
      expectedHeldFrom: '2026-01-15T03:30:00.000Z',
      expectedHeldTo: '2026-01-15T04:30:00.000Z',
    },
    {
      name: 'UTC+00:00 (0) exact closing hour 20:00',
      offset: 0,
      start: '2026-01-15T19:00:00.000Z',
      end: '2026-01-15T20:00:00.000Z',
      now: '2026-01-15T10:00:00.000Z',
      expectedHeldFrom: '2026-01-15T19:00:00.000Z',
      expectedHeldTo: '2026-01-15T20:00:00.000Z',
    },
    {
      name: 'UTC-05:00 (-300) valid morning slot',
      offset: -300,
      // 2026-01-15 08:00..09:00 site time => 13:00..14:00 UTC
      start: '2026-01-15T13:00:00.000Z',
      end: '2026-01-15T14:00:00.000Z',
      now: '2026-01-15T12:00:00.000Z',
      expectedHeldFrom: '2026-01-15T13:00:00.000Z',
      expectedHeldTo: '2026-01-15T14:00:00.000Z',
    },
  ])(
    '$name',
    ({ offset, start, end, now, expectedHeldFrom, expectedHeldTo }) => {
      const held = validateBookingTime(
        new Date(start),
        new Date(end),
        { ...BASE_SETTINGS, siteUtcOffsetMinutes: offset },
        new Date(now),
      );
      expect(held.heldFrom.toISOString()).toBe(expectedHeldFrom);
      expect(held.heldTo.toISOString()).toBe(expectedHeldTo);
    },
  );

  it('allows end exactly at site midnight when businessEndHour is 24', () => {
    const held = validateBookingTime(
      new Date('2026-01-15T23:00:00.000Z'),
      new Date('2026-01-16T00:00:00.000Z'),
      { ...BASE_SETTINGS, siteUtcOffsetMinutes: 0, businessEndHour: 24 },
      new Date('2026-01-15T10:00:00.000Z'),
    );
    expect(held.heldFrom.toISOString()).toBe('2026-01-15T23:00:00.000Z');
    expect(held.heldTo.toISOString()).toBe('2026-01-16T00:00:00.000Z');
  });

  it('allows 5-minute past grace and unchanged oldStart', () => {
    const now = new Date('2026-01-15T10:04:00.000Z');
    const start = new Date('2026-01-15T10:00:00.000Z');
    const end = new Date('2026-01-15T11:00:00.000Z');
    expect(() =>
      validateBookingTime(
        start,
        end,
        { ...BASE_SETTINGS, siteUtcOffsetMinutes: 0 },
        now,
      ),
    ).not.toThrow();

    const muchLater = new Date('2026-01-15T10:30:00.000Z');
    expect(() =>
      validateBookingTime(
        start,
        end,
        { ...BASE_SETTINGS, siteUtcOffsetMinutes: 0 },
        muchLater,
        start,
      ),
    ).not.toThrow();
  });

  it.each([
    {
      name: 'end before start',
      start: '2026-01-15T10:00:00.000Z',
      end: '2026-01-15T10:00:00.000Z',
      now: '2026-01-15T09:00:00.000Z',
      settings: { ...BASE_SETTINGS, siteUtcOffsetMinutes: 0 },
      code: 'invalid_request',
    },
    {
      name: 'start in past beyond 5m grace',
      start: '2026-01-15T10:00:00.000Z',
      end: '2026-01-15T11:00:00.000Z',
      now: '2026-01-15T10:06:00.000Z',
      settings: { ...BASE_SETTINGS, siteUtcOffsetMinutes: 0 },
      code: 'start_in_past',
    },
    {
      name: 'crosses site midnight',
      start: '2026-01-15T23:30:00.000Z',
      end: '2026-01-16T00:15:00.000Z',
      now: '2026-01-15T10:00:00.000Z',
      settings: {
        ...BASE_SETTINGS,
        siteUtcOffsetMinutes: 0,
        businessEndHour: 24,
      },
      code: 'crosses_midnight',
    },
    {
      name: 'outside business hours',
      start: '2026-01-15T07:45:00.000Z',
      end: '2026-01-15T08:30:00.000Z',
      now: '2026-01-15T07:00:00.000Z',
      settings: { ...BASE_SETTINGS, siteUtcOffsetMinutes: 0 },
      code: 'outside_hours',
    },
    {
      name: 'too long in whole held slots',
      start: '2026-01-15T10:10:00.000Z',
      end: '2026-01-15T12:05:00.000Z',
      now: '2026-01-15T09:00:00.000Z',
      settings: {
        ...BASE_SETTINGS,
        siteUtcOffsetMinutes: 0,
        maxBookingMinutes: 120,
      },
      code: 'too_long',
    },
    {
      name: 'too far ahead',
      start: '2026-02-15T10:00:00.000Z',
      end: '2026-02-15T11:00:00.000Z',
      now: '2026-01-15T10:00:00.000Z',
      settings: { ...BASE_SETTINGS, siteUtcOffsetMinutes: 0 },
      code: 'too_far_ahead',
    },
  ])('rejects $name with $code', ({ start, end, now, settings, code }) => {
    try {
      validateBookingTime(
        new Date(start),
        new Date(end),
        settings,
        new Date(now),
      );
      expect.unreachable('Expected validateBookingTime to throw');
    } catch (err) {
      expect(err).toBeInstanceOf(ApiError);
      expect((err as ApiError).status).toBe(
        code === 'invalid_request' ? 400 : 422,
      );
      expect((err as ApiError).code).toBe(code);
    }
  });
});

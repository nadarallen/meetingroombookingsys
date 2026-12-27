import type { Pool, PoolClient } from 'pg';

export type ConfirmationMode =
  'auto_confirm_checkin' | 'approval' | 'auto_confirm_only';

export interface Settings {
  businessStartHour: number;
  businessEndHour: number;
  maxBookingMinutes: number;
  bookingHorizonDays: number;
  confirmationMode: ConfirmationMode;
  checkInWindowMinutes: number;
  reminderMinutesBefore: number;
  siteUtcOffsetMinutes: number;
  updatedAt: string;
}

interface SettingsRow {
  business_start_hour: number;
  business_end_hour: number;
  max_booking_minutes: number;
  booking_horizon_days: number;
  confirmation_mode: ConfirmationMode;
  check_in_window_minutes: number;
  reminder_minutes_before: number;
  site_utc_offset_minutes: number;
  updated_at: Date;
}

function mapSettingsRow(row: SettingsRow): Settings {
  return {
    businessStartHour: row.business_start_hour,
    businessEndHour: row.business_end_hour,
    maxBookingMinutes: row.max_booking_minutes,
    bookingHorizonDays: row.booking_horizon_days,
    confirmationMode: row.confirmation_mode,
    checkInWindowMinutes: row.check_in_window_minutes,
    reminderMinutesBefore: row.reminder_minutes_before,
    siteUtcOffsetMinutes: row.site_utc_offset_minutes,
    updatedAt: row.updated_at.toISOString(),
  };
}

export async function getSettings(db: Pool | PoolClient): Promise<Settings> {
  const result = await db.query<SettingsRow>(
    `SELECT business_start_hour, business_end_hour, max_booking_minutes,
            booking_horizon_days, confirmation_mode, check_in_window_minutes,
            reminder_minutes_before, site_utc_offset_minutes, updated_at
     FROM settings
     WHERE id = 1`,
  );
  const row = result.rows[0];
  if (!row) {
    throw new Error('Settings row missing');
  }
  return mapSettingsRow(row);
}

export async function updateSettings(
  pool: Pool,
  input: Omit<Settings, 'updatedAt'>,
  now: Date,
): Promise<Settings> {
  const result = await pool.query<SettingsRow>(
    `UPDATE settings
     SET business_start_hour = $1,
         business_end_hour = $2,
         max_booking_minutes = $3,
         booking_horizon_days = $4,
         confirmation_mode = $5,
         check_in_window_minutes = $6,
         reminder_minutes_before = $7,
         site_utc_offset_minutes = $8,
         updated_at = $9
     WHERE id = 1
     RETURNING business_start_hour, business_end_hour, max_booking_minutes,
               booking_horizon_days, confirmation_mode, check_in_window_minutes,
               reminder_minutes_before, site_utc_offset_minutes, updated_at`,
    [
      input.businessStartHour,
      input.businessEndHour,
      input.maxBookingMinutes,
      input.bookingHorizonDays,
      input.confirmationMode,
      input.checkInWindowMinutes,
      input.reminderMinutesBefore,
      input.siteUtcOffsetMinutes,
      now,
    ],
  );
  const row = result.rows[0];
  if (!row) {
    throw new Error('Settings row missing');
  }
  return mapSettingsRow(row);
}

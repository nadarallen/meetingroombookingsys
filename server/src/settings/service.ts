import type { Pool } from 'pg';
import type { Clock } from '../clock.js';
import { ApiError } from '../errors.js';
import { getSettings, type Settings, updateSettings } from './repository.js';

export class SettingsService {
  constructor(
    private readonly pool: Pool,
    private readonly clock: Clock,
  ) {}

  async get(): Promise<Settings> {
    return getSettings(this.pool);
  }

  async put(input: Omit<Settings, 'updatedAt'>): Promise<Settings> {
    if (input.businessEndHour <= input.businessStartHour) {
      throw new ApiError(
        400,
        'invalid_request',
        'businessEndHour must be after businessStartHour',
      );
    }
    if (input.maxBookingMinutes % 15 !== 0) {
      throw new ApiError(
        400,
        'invalid_request',
        'maxBookingMinutes must be a multiple of 15',
      );
    }
    if (input.siteUtcOffsetMinutes % 15 !== 0) {
      throw new ApiError(
        400,
        'invalid_request',
        'siteUtcOffsetMinutes must be a multiple of 15',
      );
    }
    return updateSettings(this.pool, input, this.clock());
  }
}

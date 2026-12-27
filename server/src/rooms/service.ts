import { randomUUID } from 'node:crypto';
import type { Pool } from 'pg';
import { ResourceIdPattern } from '../amenities/schemas.js';
import type { Clock } from '../clock.js';
import { ApiError } from '../errors.js';
import { buildPage, decodeCursor, type PageResult } from '../pagination.js';
import { sanitizeTextField } from '../text.js';
import {
  cancelUpcomingRoomBookings,
  findExistingAmenityIds,
  findRoomImageById,
  listRooms,
  lockActiveRoom,
  markRoomDeleted,
  type Room,
  replaceRoomImage,
  upsertRoom,
} from './repository.js';

export type SupportedImageType = 'image/png' | 'image/jpeg' | 'image/webp';

export function detectImageContentType(buf: Buffer): SupportedImageType | null {
  if (
    buf.length >= 8 &&
    buf[0] === 0x89 &&
    buf[1] === 0x50 &&
    buf[2] === 0x4e &&
    buf[3] === 0x47 &&
    buf[4] === 0x0d &&
    buf[5] === 0x0a &&
    buf[6] === 0x1a &&
    buf[7] === 0x0a
  ) {
    return 'image/png';
  }
  if (
    buf.length >= 3 &&
    buf[0] === 0xff &&
    buf[1] === 0xd8 &&
    buf[2] === 0xff
  ) {
    return 'image/jpeg';
  }
  if (
    buf.length >= 12 &&
    buf.subarray(0, 4).toString('ascii') === 'RIFF' &&
    buf.subarray(8, 12).toString('ascii') === 'WEBP'
  ) {
    return 'image/webp';
  }
  return null;
}

const IMAGE_PATH_REGEX =
  /^\/v1\/images\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function isValidImageUrl(url: string): boolean {
  if (IMAGE_PATH_REGEX.test(url)) {
    return true;
  }
  try {
    const parsed = new URL(url);
    return (
      parsed.protocol === 'https:' &&
      parsed.username === '' &&
      parsed.password === ''
    );
  } catch {
    return false;
  }
}

export class RoomsService {
  constructor(
    private readonly pool: Pool,
    private readonly clock: Clock,
  ) {}

  async list(options: {
    cursor?: string | undefined;
    limit?: number | undefined;
  }): Promise<PageResult<Room>> {
    const limit = options.limit ?? 100;
    const decoded =
      options.cursor !== undefined
        ? decodeCursor(options.cursor, new RegExp(ResourceIdPattern))
        : undefined;
    const rows = await listRooms(this.pool, {
      cursor: decoded,
      limit,
    });
    return buildPage(rows, limit, (r) => ({ key: r.name, id: r.id }));
  }

  async put(
    id: string,
    body: {
      name: string;
      capacity: number;
      location: string;
      description?: string | null | undefined;
      imageUrl?: string | null | undefined;
      amenityIds: string[];
      latitude?: number | null | undefined;
      longitude?: number | null | undefined;
      isActive: boolean;
    },
  ): Promise<Room> {
    const name = sanitizeTextField(body.name, 'name', 120);
    const location = sanitizeTextField(body.location, 'location', 200, {
      allowEmpty: true,
    });
    const description =
      body.description != null
        ? sanitizeTextField(body.description, 'description', 2000, {
            allowEmpty: true,
            allowNewlines: true,
          })
        : null;

    const imageUrl = body.imageUrl ?? null;
    if (imageUrl !== null && !isValidImageUrl(imageUrl)) {
      throw new ApiError(
        400,
        'invalid_request',
        'imageUrl must be an https URL or a /v1/images/ path',
      );
    }

    const uniqueAmenityIds = [...new Set(body.amenityIds)];
    if (uniqueAmenityIds.length > 0) {
      const existing = await findExistingAmenityIds(
        this.pool,
        uniqueAmenityIds,
      );
      for (const amenityId of uniqueAmenityIds) {
        if (!existing.has(amenityId)) {
          throw new ApiError(
            400,
            'invalid_request',
            `Unknown amenityId: ${amenityId}`,
          );
        }
      }
    }

    return upsertRoom(this.pool, {
      id,
      name,
      capacity: body.capacity,
      location,
      description,
      imageUrl,
      amenityIds: uniqueAmenityIds,
      latitude: body.latitude ?? null,
      longitude: body.longitude ?? null,
      isActive: body.isActive,
      now: this.clock(),
    });
  }

  async remove(id: string): Promise<void> {
    const now = this.clock();
    const client = await this.pool.connect();
    try {
      await client.query('BEGIN');
      const found = await lockActiveRoom(client, id);
      if (!found) {
        throw new ApiError(404, 'not_found', 'Room not found');
      }
      await cancelUpcomingRoomBookings(client, id, now);
      await markRoomDeleted(client, id, now);
      await client.query('COMMIT');
    } catch (err) {
      await client.query('ROLLBACK');
      throw err;
    } finally {
      client.release();
    }
  }

  async uploadImage(
    roomId: string,
    data: Buffer,
  ): Promise<{ imageUrl: string }> {
    const contentType = detectImageContentType(data);
    if (!contentType) {
      throw new ApiError(
        415,
        'unsupported_type',
        'Image must be PNG, JPEG, or WebP',
      );
    }

    const now = this.clock();
    const imageId = randomUUID();
    const imageUrl = `/v1/images/${imageId}`;

    const client = await this.pool.connect();
    try {
      await client.query('BEGIN');
      const found = await lockActiveRoom(client, roomId);
      if (!found) {
        throw new ApiError(404, 'not_found', 'Room not found');
      }
      await replaceRoomImage(client, {
        imageId,
        roomId,
        contentType,
        data,
        imageUrl,
        now,
      });
      await client.query('COMMIT');
      return { imageUrl };
    } catch (err) {
      await client.query('ROLLBACK');
      throw err;
    } finally {
      client.release();
    }
  }

  async getImage(
    imageId: string,
  ): Promise<{ contentType: string; data: Buffer }> {
    const image = await findRoomImageById(this.pool, imageId);
    if (!image) {
      throw new ApiError(404, 'not_found', 'Image not found');
    }
    return image;
  }
}

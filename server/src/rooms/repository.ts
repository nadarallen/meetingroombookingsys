import type { Pool, PoolClient } from 'pg';
import type { Cursor } from '../pagination.js';

export interface Room {
  id: string;
  name: string;
  capacity: number;
  location: string;
  description: string | null;
  imageUrl: string | null;
  amenityIds: string[];
  latitude: number | null;
  longitude: number | null;
  isActive: boolean;
  updatedAt: string;
}

interface RoomRow {
  id: string;
  name: string;
  capacity: number;
  location: string;
  description: string | null;
  image_url: string | null;
  amenity_ids: string[];
  latitude: number | null;
  longitude: number | null;
  is_active: boolean;
  updated_at: Date;
}

function mapRoomRow(row: RoomRow): Room {
  return {
    id: row.id,
    name: row.name,
    capacity: row.capacity,
    location: row.location,
    description: row.description,
    imageUrl: row.image_url,
    amenityIds: row.amenity_ids,
    latitude: row.latitude,
    longitude: row.longitude,
    isActive: row.is_active,
    updatedAt: row.updated_at.toISOString(),
  };
}

export async function listRooms(
  pool: Pool,
  options: {
    cursor?: Cursor | undefined;
    limit: number;
  },
): Promise<Room[]> {
  const params: unknown[] = [];
  const conditions: string[] = ['deleted_at IS NULL'];

  if (options.cursor !== undefined) {
    params.push(options.cursor.key, options.cursor.id);
    const pKey = `$${params.length - 1}`;
    const pId = `$${params.length}`;
    conditions.push(`(name COLLATE "C", id) > (${pKey}, ${pId})`);
  }

  params.push(options.limit + 1);
  const limitParam = `$${params.length}`;

  const result = await pool.query<RoomRow>(
    `SELECT id, name, capacity, location, description, image_url, amenity_ids, latitude, longitude, is_active, updated_at
     FROM rooms
     WHERE ${conditions.join(' AND ')}
     ORDER BY name COLLATE "C" ASC, id ASC
     LIMIT ${limitParam}`,
    params,
  );

  return result.rows.map(mapRoomRow);
}

export async function findExistingAmenityIds(
  pool: Pool,
  ids: string[],
): Promise<Set<string>> {
  if (ids.length === 0) {
    return new Set();
  }
  const result = await pool.query<{ id: string }>(
    `SELECT id FROM amenities WHERE id = ANY($1::text[]) AND deleted_at IS NULL`,
    [ids],
  );
  return new Set(result.rows.map((r) => r.id));
}

export async function upsertRoom(
  pool: Pool,
  input: {
    id: string;
    name: string;
    capacity: number;
    location: string;
    description: string | null;
    imageUrl: string | null;
    amenityIds: string[];
    latitude: number | null;
    longitude: number | null;
    isActive: boolean;
    now: Date;
  },
): Promise<Room> {
  const result = await pool.query<RoomRow>(
    `INSERT INTO rooms (
       id, name, capacity, location, description, image_url, amenity_ids,
       latitude, longitude, is_active, deleted_at, updated_at
     )
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, NULL, $11)
     ON CONFLICT (id) DO UPDATE
     SET name = EXCLUDED.name,
         capacity = EXCLUDED.capacity,
         location = EXCLUDED.location,
         description = EXCLUDED.description,
         image_url = EXCLUDED.image_url,
         amenity_ids = EXCLUDED.amenity_ids,
         latitude = EXCLUDED.latitude,
         longitude = EXCLUDED.longitude,
         is_active = EXCLUDED.is_active,
         deleted_at = NULL,
         updated_at = EXCLUDED.updated_at
     RETURNING id, name, capacity, location, description, image_url, amenity_ids, latitude, longitude, is_active, updated_at`,
    [
      input.id,
      input.name,
      input.capacity,
      input.location,
      input.description,
      input.imageUrl,
      input.amenityIds,
      input.latitude,
      input.longitude,
      input.isActive,
      input.now,
    ],
  );
  const row = result.rows[0];
  if (!row) {
    throw new Error('Upsert room returned no row');
  }
  return mapRoomRow(row);
}

export async function lockActiveRoom(
  client: PoolClient,
  id: string,
): Promise<boolean> {
  const result = await client.query<{ id: string }>(
    `SELECT id FROM rooms WHERE id = $1 AND deleted_at IS NULL FOR UPDATE`,
    [id],
  );
  return result.rows.length > 0;
}

export async function cancelUpcomingRoomBookings(
  client: PoolClient,
  roomId: string,
  now: Date,
): Promise<void> {
  await client.query(
    `UPDATE bookings
     SET status = 'cancelled', updated_at = $1
     WHERE room_id = $2
       AND status IN ('pending', 'confirmed')
       AND end_at > $1`,
    [now, roomId],
  );
}

export async function markRoomDeleted(
  client: PoolClient,
  roomId: string,
  now: Date,
): Promise<void> {
  await client.query(
    `UPDATE rooms SET deleted_at = $1, updated_at = $1 WHERE id = $2`,
    [now, roomId],
  );
}

export async function replaceRoomImage(
  client: PoolClient,
  input: {
    imageId: string;
    roomId: string;
    contentType: string;
    data: Buffer;
    imageUrl: string;
    now: Date;
  },
): Promise<void> {
  await client.query(`DELETE FROM room_images WHERE room_id = $1`, [
    input.roomId,
  ]);
  await client.query(
    `INSERT INTO room_images (id, room_id, content_type, data, created_at)
     VALUES ($1, $2, $3, $4, $5)`,
    [input.imageId, input.roomId, input.contentType, input.data, input.now],
  );
  await client.query(
    `UPDATE rooms SET image_url = $1, updated_at = $2 WHERE id = $3`,
    [input.imageUrl, input.now, input.roomId],
  );
}

export async function findRoomImageById(
  pool: Pool,
  imageId: string,
): Promise<{ contentType: string; data: Buffer } | null> {
  const result = await pool.query<{ content_type: string; data: Buffer }>(
    `SELECT content_type, data FROM room_images WHERE id = $1`,
    [imageId],
  );
  const row = result.rows[0];
  if (!row) {
    return null;
  }
  return {
    contentType: row.content_type,
    data: row.data,
  };
}

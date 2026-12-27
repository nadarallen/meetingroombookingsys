import type { Pool } from 'pg';
import type { Cursor } from '../pagination.js';

export interface Amenity {
  id: string;
  name: string;
  description: string | null;
  icon: string | null;
  updatedAt: string;
}

interface AmenityRow {
  id: string;
  name: string;
  description: string | null;
  icon: string | null;
  updated_at: Date;
}

function mapAmenityRow(row: AmenityRow): Amenity {
  return {
    id: row.id,
    name: row.name,
    description: row.description,
    icon: row.icon,
    updatedAt: row.updated_at.toISOString(),
  };
}

export async function listAmenities(
  pool: Pool,
  options: {
    cursor?: Cursor | undefined;
    limit: number;
  },
): Promise<Amenity[]> {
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

  const result = await pool.query<AmenityRow>(
    `SELECT id, name, description, icon, updated_at
     FROM amenities
     WHERE ${conditions.join(' AND ')}
     ORDER BY name COLLATE "C" ASC, id ASC
     LIMIT ${limitParam}`,
    params,
  );

  return result.rows.map(mapAmenityRow);
}

export async function upsertAmenity(
  pool: Pool,
  input: {
    id: string;
    name: string;
    description: string | null;
    icon: string | null;
    now: Date;
  },
): Promise<Amenity> {
  const result = await pool.query<AmenityRow>(
    `INSERT INTO amenities (id, name, description, icon, deleted_at, updated_at)
     VALUES ($1, $2, $3, $4, NULL, $5)
     ON CONFLICT (id) DO UPDATE
     SET name = EXCLUDED.name,
         description = EXCLUDED.description,
         icon = EXCLUDED.icon,
         deleted_at = NULL,
         updated_at = EXCLUDED.updated_at
     RETURNING id, name, description, icon, updated_at`,
    [input.id, input.name, input.description, input.icon, input.now],
  );
  const row = result.rows[0];
  if (!row) {
    throw new Error('Upsert amenity returned no row');
  }
  return mapAmenityRow(row);
}

export async function softDeleteAmenity(
  pool: Pool,
  id: string,
  now: Date,
): Promise<boolean> {
  const result = await pool.query(
    `UPDATE amenities
     SET deleted_at = $1, updated_at = $1
     WHERE id = $2 AND deleted_at IS NULL`,
    [now, id],
  );
  return (result.rowCount ?? 0) > 0;
}

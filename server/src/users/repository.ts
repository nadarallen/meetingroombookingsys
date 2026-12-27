import type { Pool, PoolClient } from 'pg';
import type { Cursor } from '../pagination.js';

export interface PublicUser {
  id: string;
  email: string;
  fullName: string;
  employeeId: string;
  department: string;
  role: 'member' | 'admin';
  isActive: boolean;
  createdAt: string;
  updatedAt: string;
}

interface UserRow {
  id: string;
  email: string;
  full_name: string;
  employee_id: string;
  department: string;
  role: 'member' | 'admin';
  is_active: boolean;
  created_at: Date;
  updated_at: Date;
}

function mapUserRow(row: UserRow): PublicUser {
  return {
    id: row.id,
    email: row.email,
    fullName: row.full_name,
    employeeId: row.employee_id,
    department: row.department,
    role: row.role,
    isActive: row.is_active,
    createdAt: row.created_at.toISOString(),
    updatedAt: row.updated_at.toISOString(),
  };
}

function escapeLikePattern(input: string): string {
  return input.replace(/\\/g, '\\\\').replace(/%/g, '\\%').replace(/_/g, '\\_');
}

export async function listUsers(
  pool: Pool,
  options: {
    query?: string | undefined;
    cursor?: Cursor | undefined;
    limit: number;
  },
): Promise<PublicUser[]> {
  const params: unknown[] = [];
  const conditions: string[] = [];

  if (options.query !== undefined && options.query.length > 0) {
    params.push(`%${escapeLikePattern(options.query)}%`);
    const p = `$${params.length}`;
    conditions.push(
      `(full_name ILIKE ${p} ESCAPE '\\' OR email ILIKE ${p} ESCAPE '\\')`,
    );
  }

  if (options.cursor !== undefined) {
    params.push(options.cursor.key, options.cursor.id);
    const pKey = `$${params.length - 1}`;
    const pId = `$${params.length}`;
    conditions.push(`(full_name COLLATE "C", id) > (${pKey}, ${pId}::uuid)`);
  }

  params.push(options.limit + 1);
  const limitParam = `$${params.length}`;

  const whereClause =
    conditions.length > 0 ? `WHERE ${conditions.join(' AND ')}` : '';

  const result = await pool.query<UserRow>(
    `SELECT id, email, full_name, employee_id, department, role, is_active, created_at, updated_at
     FROM users
     ${whereClause}
     ORDER BY full_name COLLATE "C" ASC, id ASC
     LIMIT ${limitParam}`,
    params,
  );

  return result.rows.map(mapUserRow);
}

export async function lockTargetAndActiveAdmins(
  client: PoolClient,
  targetId: string,
): Promise<PublicUser[]> {
  const result = await client.query<UserRow>(
    `SELECT id, email, full_name, employee_id, department, role, is_active, created_at, updated_at
     FROM users
     WHERE id = $1 OR (role = 'admin' AND is_active = true)
     ORDER BY id ASC
     FOR UPDATE`,
    [targetId],
  );
  return result.rows.map(mapUserRow);
}

export async function updateUserRoleAndActive(
  client: PoolClient,
  id: string,
  role: 'member' | 'admin',
  isActive: boolean,
  now: Date,
): Promise<PublicUser> {
  const result = await client.query<UserRow>(
    `UPDATE users
     SET role = $1, is_active = $2, updated_at = $3
     WHERE id = $4
     RETURNING id, email, full_name, employee_id, department, role, is_active, created_at, updated_at`,
    [role, isActive, now, id],
  );
  const row = result.rows[0];
  if (!row) {
    throw new Error('User disappeared during update');
  }
  return mapUserRow(row);
}

export async function revokeUserRefreshTokens(
  client: PoolClient,
  userId: string,
  now: Date,
): Promise<void> {
  await client.query(
    `UPDATE refresh_tokens
     SET revoked_at = $1
     WHERE user_id = $2 AND revoked_at IS NULL`,
    [now, userId],
  );
}

export async function upsertPasswordResetCode(
  pool: Pool,
  userId: string,
  codeHash: Buffer,
  expiresAt: Date,
): Promise<void> {
  await pool.query(
    `INSERT INTO password_reset_codes (user_id, code_hash, expires_at, failed_attempts)
     VALUES ($1, $2, $3, 0)
     ON CONFLICT (user_id) DO UPDATE
     SET code_hash = EXCLUDED.code_hash,
         expires_at = EXCLUDED.expires_at,
         failed_attempts = 0`,
    [userId, codeHash, expiresAt],
  );
}

export async function userExists(pool: Pool, id: string): Promise<boolean> {
  const result = await pool.query<{ id: string }>(
    'SELECT id FROM users WHERE id = $1',
    [id],
  );
  return result.rows.length > 0;
}

export async function promoteUserToAdminByEmail(
  pool: Pool,
  email: string,
  now: Date,
): Promise<string | null> {
  const result = await pool.query<{ id: string }>(
    `UPDATE users
     SET role = 'admin', updated_at = $1
     WHERE email = $2 AND is_active = true
     RETURNING id`,
    [now, email],
  );
  return result.rows[0]?.id ?? null;
}

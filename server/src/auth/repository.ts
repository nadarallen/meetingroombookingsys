import type { Pool, PoolClient } from 'pg';

export type Queryable = Pool | PoolClient;

export interface UserRecord {
  id: string;
  email: string;
  passwordHash: string;
  fullName: string;
  employeeId: string;
  department: string;
  role: 'member' | 'admin';
  isActive: boolean;
  createdAt: Date;
  updatedAt: Date;
}

export interface RefreshTokenRecord {
  tokenHash: Buffer;
  familyId: string;
  userId: string;
  expiresAt: Date;
  replacedAt: Date | null;
  revokedAt: Date | null;
  createdAt: Date;
}

export interface ResetCodeRecord {
  userId: string;
  codeHash: Buffer;
  expiresAt: Date;
  failedAttempts: number;
}

interface UserRow {
  id: string;
  email: string;
  password_hash: string;
  full_name: string;
  employee_id: string;
  department: string;
  role: 'member' | 'admin';
  is_active: boolean;
  created_at: Date;
  updated_at: Date;
}

function mapUserRow(row: UserRow): UserRecord {
  return {
    id: row.id,
    email: row.email,
    passwordHash: row.password_hash,
    fullName: row.full_name,
    employeeId: row.employee_id,
    department: row.department,
    role: row.role,
    isActive: row.is_active,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

const USER_COLUMNS =
  'id, email, password_hash, full_name, employee_id, department, role, is_active, created_at, updated_at';

export async function findUserById(
  db: Queryable,
  id: string,
): Promise<UserRecord | null> {
  const res = await db.query<UserRow>(
    `SELECT ${USER_COLUMNS} FROM users WHERE id = $1`,
    [id],
  );
  const row = res.rows[0];
  return row ? mapUserRow(row) : null;
}

export async function findUserByEmail(
  db: Queryable,
  email: string,
): Promise<UserRecord | null> {
  const res = await db.query<UserRow>(
    `SELECT ${USER_COLUMNS} FROM users WHERE email = $1`,
    [email],
  );
  const row = res.rows[0];
  return row ? mapUserRow(row) : null;
}

export async function insertUser(
  db: Queryable,
  params: {
    id: string;
    email: string;
    passwordHash: string;
    fullName: string;
    employeeId: string;
    department: string;
    now: Date;
  },
): Promise<UserRecord> {
  const res = await db.query<UserRow>(
    `INSERT INTO users (id, email, password_hash, full_name, employee_id, department, role, is_active, created_at, updated_at)
		 VALUES ($1, $2, $3, $4, $5, $6, 'member', true, $7, $7)
		 RETURNING ${USER_COLUMNS}`,
    [
      params.id,
      params.email,
      params.passwordHash,
      params.fullName,
      params.employeeId,
      params.department,
      params.now,
    ],
  );
  const row = res.rows[0];
  if (!row) {
    throw new Error('Insert user returned no row');
  }
  return mapUserRow(row);
}

export async function updateUserProfile(
  db: Queryable,
  params: {
    id: string;
    fullName: string;
    employeeId: string;
    department: string;
    now: Date;
  },
): Promise<UserRecord | null> {
  const res = await db.query<UserRow>(
    `UPDATE users
		 SET full_name = $2, employee_id = $3, department = $4, updated_at = $5
		 WHERE id = $1
		 RETURNING ${USER_COLUMNS}`,
    [
      params.id,
      params.fullName,
      params.employeeId,
      params.department,
      params.now,
    ],
  );
  const row = res.rows[0];
  return row ? mapUserRow(row) : null;
}

export async function updateUserPassword(
  db: Queryable,
  userId: string,
  passwordHash: string,
  now: Date,
): Promise<void> {
  await db.query(
    'UPDATE users SET password_hash = $2, updated_at = $3 WHERE id = $1',
    [userId, passwordHash, now],
  );
}

export async function insertRefreshToken(
  db: Queryable,
  params: {
    tokenHash: Buffer;
    familyId: string;
    userId: string;
    expiresAt: Date;
    now: Date;
  },
): Promise<void> {
  await db.query(
    `INSERT INTO refresh_tokens (token_hash, family_id, user_id, expires_at, created_at)
		 VALUES ($1, $2, $3, $4, $5)`,
    [
      params.tokenHash,
      params.familyId,
      params.userId,
      params.expiresAt,
      params.now,
    ],
  );
}

export async function findRefreshTokenForUpdate(
  client: PoolClient,
  tokenHash: Buffer,
): Promise<RefreshTokenRecord | null> {
  const res = await client.query<{
    token_hash: Buffer;
    family_id: string;
    user_id: string;
    expires_at: Date;
    replaced_at: Date | null;
    revoked_at: Date | null;
    created_at: Date;
  }>(
    `SELECT token_hash, family_id, user_id, expires_at, replaced_at, revoked_at, created_at
		 FROM refresh_tokens
		 WHERE token_hash = $1
		 FOR UPDATE`,
    [tokenHash],
  );
  const row = res.rows[0];
  if (!row) {
    return null;
  }
  return {
    tokenHash: row.token_hash,
    familyId: row.family_id,
    userId: row.user_id,
    expiresAt: row.expires_at,
    replacedAt: row.replaced_at,
    revokedAt: row.revoked_at,
    createdAt: row.created_at,
  };
}

export async function markRefreshTokenReplaced(
  client: PoolClient,
  tokenHash: Buffer,
  now: Date,
): Promise<void> {
  await client.query(
    'UPDATE refresh_tokens SET replaced_at = $2 WHERE token_hash = $1',
    [tokenHash, now],
  );
}

export async function revokeRefreshTokenFamily(
  db: Queryable,
  familyId: string,
  now: Date,
): Promise<void> {
  await db.query(
    'UPDATE refresh_tokens SET revoked_at = $2 WHERE family_id = $1 AND revoked_at IS NULL',
    [familyId, now],
  );
}

export async function revokeAllUserRefreshTokens(
  db: Queryable,
  userId: string,
  now: Date,
): Promise<void> {
  await db.query(
    'UPDATE refresh_tokens SET revoked_at = $2 WHERE user_id = $1 AND revoked_at IS NULL',
    [userId, now],
  );
}

export async function revokeRefreshTokenByHash(
  db: Queryable,
  tokenHash: Buffer,
  now: Date,
): Promise<void> {
  await db.query(
    'UPDATE refresh_tokens SET revoked_at = $2 WHERE token_hash = $1 AND revoked_at IS NULL',
    [tokenHash, now],
  );
}

export async function pruneAndCountLoginFailures(
  db: Queryable,
  emailHash: Buffer,
  windowStart: Date,
): Promise<{ count: number; oldestFailedAt: Date | null }> {
  await db.query(
    'DELETE FROM login_failures WHERE email_hash = $1 AND failed_at < $2',
    [emailHash, windowStart],
  );
  const res = await db.query<{ count: string; oldest_failed_at: Date | null }>(
    'SELECT count(*)::text AS count, min(failed_at) AS oldest_failed_at FROM login_failures WHERE email_hash = $1 AND failed_at >= $2',
    [emailHash, windowStart],
  );
  return {
    count: Number.parseInt(res.rows[0]?.count ?? '0', 10),
    oldestFailedAt: res.rows[0]?.oldest_failed_at ?? null,
  };
}

export async function recordLoginFailure(
  db: Queryable,
  emailHash: Buffer,
  now: Date,
): Promise<void> {
  await db.query(
    'INSERT INTO login_failures (email_hash, failed_at) VALUES ($1, $2)',
    [emailHash, now],
  );
}

export async function clearLoginFailures(
  db: Queryable,
  emailHash: Buffer,
): Promise<void> {
  await db.query('DELETE FROM login_failures WHERE email_hash = $1', [
    emailHash,
  ]);
}

export async function findResetCodeForUpdate(
  client: PoolClient,
  userId: string,
): Promise<ResetCodeRecord | null> {
  const res = await client.query<{
    user_id: string;
    code_hash: Buffer;
    expires_at: Date;
    failed_attempts: number;
  }>(
    `SELECT user_id, code_hash, expires_at, failed_attempts
		 FROM password_reset_codes
		 WHERE user_id = $1
		 FOR UPDATE`,
    [userId],
  );
  const row = res.rows[0];
  if (!row) {
    return null;
  }
  return {
    userId: row.user_id,
    codeHash: row.code_hash,
    expiresAt: row.expires_at,
    failedAttempts: row.failed_attempts,
  };
}

export async function incrementResetCodeFailures(
  client: PoolClient,
  userId: string,
): Promise<void> {
  await client.query(
    'UPDATE password_reset_codes SET failed_attempts = failed_attempts + 1 WHERE user_id = $1',
    [userId],
  );
}

export async function deleteResetCode(
  client: PoolClient,
  userId: string,
): Promise<void> {
  await client.query('DELETE FROM password_reset_codes WHERE user_id = $1', [
    userId,
  ]);
}

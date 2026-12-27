import {
  createHash,
  randomBytes,
  randomUUID,
  timingSafeEqual,
} from 'node:crypto';
import type { Pool, PoolClient } from 'pg';
import type { Clock } from '../clock.js';
import type { Config } from '../config.js';
import { withTransaction } from '../db/pool.js';
import { ApiError } from '../errors.js';
import { sanitizeTextField } from '../text.js';
import { signAccessToken } from './jwt.js';
import {
  getDummyPasswordHash,
  hashPassword,
  verifyPassword,
} from './password.js';
import {
  clearLoginFailures,
  deleteResetCode,
  findRefreshTokenForUpdate,
  findResetCodeForUpdate,
  findUserByEmail,
  findUserById,
  incrementResetCodeFailures,
  insertRefreshToken,
  insertUser,
  markRefreshTokenReplaced,
  pruneAndCountLoginFailures,
  recordLoginFailure,
  revokeAllUserRefreshTokens,
  revokeRefreshTokenByHash,
  revokeRefreshTokenFamily,
  type UserRecord,
  updateUserPassword,
  updateUserProfile,
} from './repository.js';

const REFRESH_TOKEN_TTL_MS = 30 * 24 * 60 * 60 * 1000;
const REFRESH_REUSE_GRACE_MS = 10 * 1000;
const LOGIN_FAILURE_WINDOW_MS = 15 * 60 * 1000;
const MAX_LOGIN_FAILURES = 10;
const MAX_RESET_FAILURES = 5;

export interface SerializedUser {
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

export interface SessionResponse {
  user: SerializedUser;
  accessToken: string;
  accessTokenExpiresAt: string;
  refreshToken: string;
}

export function serializeUser(user: UserRecord): SerializedUser {
  return {
    id: user.id,
    email: user.email,
    fullName: user.fullName,
    employeeId: user.employeeId,
    department: user.department,
    role: user.role,
    isActive: user.isActive,
    createdAt: user.createdAt.toISOString(),
    updatedAt: user.updatedAt.toISOString(),
  };
}

function normalizeEmail(email: string): string {
  return email.trim().toLowerCase();
}

function sha256(value: string): Buffer {
  return createHash('sha256').update(value, 'utf8').digest();
}

async function issueSession(
  db: Pool | PoolClient,
  user: UserRecord,
  config: Config,
  clock: Clock,
  familyId: string = randomUUID(),
): Promise<SessionResponse> {
  const now = clock();
  const refreshToken = randomBytes(32).toString('base64url');
  const tokenHash = sha256(refreshToken);
  const expiresAt = new Date(now.getTime() + REFRESH_TOKEN_TTL_MS);

  await insertRefreshToken(db, {
    tokenHash,
    familyId,
    userId: user.id,
    expiresAt,
    now,
  });

  const access = await signAccessToken(user.id, config.jwtSecret, clock);

  return {
    user: serializeUser(user),
    accessToken: access.token,
    accessTokenExpiresAt: access.expiresAt.toISOString(),
    refreshToken,
  };
}

function computeRetryAfterSeconds(
  oldestFailedAt: Date | null,
  now: Date,
): number {
  if (!oldestFailedAt) {
    return Math.ceil(LOGIN_FAILURE_WINDOW_MS / 1000);
  }
  const remainingMs =
    oldestFailedAt.getTime() + LOGIN_FAILURE_WINDOW_MS - now.getTime();
  return Math.max(1, Math.ceil(remainingMs / 1000));
}

function assertPasswordStrength(password: string): void {
  if (password.length < 10) {
    throw new ApiError(
      422,
      'weak_password',
      'Password must be at least 10 characters',
    );
  }
}

export class AuthService {
  constructor(
    private readonly pool: Pool,
    private readonly config: Config,
    private readonly clock: Clock,
    private readonly hashPasswordFn: (
      password: string,
    ) => Promise<string> = hashPassword,
  ) {}

  async register(input: {
    email: string;
    password: string;
    fullName: string;
    employeeId: string;
    department: string;
  }): Promise<SessionResponse> {
    assertPasswordStrength(input.password);
    const email = normalizeEmail(input.email);
    const fullName = sanitizeTextField(input.fullName, 'fullName', 100);
    const employeeId = sanitizeTextField(input.employeeId, 'employeeId', 50);
    const department = sanitizeTextField(input.department, 'department', 50);
    const passwordHash = await hashPassword(input.password);
    const now = this.clock();

    try {
      return await withTransaction(this.pool, async (client) => {
        const user = await insertUser(client, {
          id: randomUUID(),
          email,
          passwordHash,
          fullName,
          employeeId,
          department,
          now,
        });
        return issueSession(client, user, this.config, this.clock);
      });
    } catch (err) {
      const pgErr = err as { code?: string };
      if (pgErr.code === '23505') {
        throw new ApiError(409, 'email_taken', 'Email is already registered');
      }
      throw err;
    }
  }

  async login(input: {
    email: string;
    password: string;
  }): Promise<SessionResponse> {
    const email = normalizeEmail(input.email);
    const emailHash = sha256(email);
    const now = this.clock();
    const windowStart = new Date(now.getTime() - LOGIN_FAILURE_WINDOW_MS);

    const failures = await pruneAndCountLoginFailures(
      this.pool,
      emailHash,
      windowStart,
    );
    if (failures.count >= MAX_LOGIN_FAILURES) {
      throw new ApiError(
        429,
        'rate_limited',
        'Too many failed login attempts',
        computeRetryAfterSeconds(failures.oldestFailedAt, now),
      );
    }

    const user = await findUserByEmail(this.pool, email);
    const hashToVerify = user
      ? user.passwordHash
      : await getDummyPasswordHash();
    const passwordValid = await verifyPassword(input.password, hashToVerify);

    if (!user || !passwordValid) {
      await recordLoginFailure(this.pool, emailHash, now);
      throw new ApiError(
        401,
        'invalid_credentials',
        'Invalid email or password',
      );
    }

    if (!user.isActive) {
      throw new ApiError(403, 'account_disabled', 'Account is disabled');
    }

    await clearLoginFailures(this.pool, emailHash);
    return issueSession(this.pool, user, this.config, this.clock);
  }

  async refresh(refreshToken: string): Promise<SessionResponse> {
    const tokenHash = sha256(refreshToken);
    const now = this.clock();

    type RefreshOutcome =
      | { ok: true; session: SessionResponse }
      | {
          ok: false;
          status: number;
          code: 'invalid_refresh_token' | 'account_disabled';
          message: string;
        };

    const outcome = await withTransaction<RefreshOutcome>(
      this.pool,
      async (client) => {
        const tokenRow = await findRefreshTokenForUpdate(client, tokenHash);
        if (
          !tokenRow ||
          tokenRow.revokedAt !== null ||
          tokenRow.expiresAt.getTime() <= now.getTime()
        ) {
          return {
            ok: false,
            status: 401,
            code: 'invalid_refresh_token',
            message: 'Invalid refresh token',
          };
        }

        if (tokenRow.replacedAt !== null) {
          const elapsedMs = now.getTime() - tokenRow.replacedAt.getTime();
          if (elapsedMs > REFRESH_REUSE_GRACE_MS) {
            await revokeRefreshTokenFamily(client, tokenRow.familyId, now);
          }
          return {
            ok: false,
            status: 401,
            code: 'invalid_refresh_token',
            message: 'Invalid refresh token',
          };
        }

        const user = await findUserById(client, tokenRow.userId);
        if (!user) {
          return {
            ok: false,
            status: 401,
            code: 'invalid_refresh_token',
            message: 'Invalid refresh token',
          };
        }
        if (!user.isActive) {
          return {
            ok: false,
            status: 403,
            code: 'account_disabled',
            message: 'Account is disabled',
          };
        }

        await markRefreshTokenReplaced(client, tokenHash, now);
        const session = await issueSession(
          client,
          user,
          this.config,
          this.clock,
          tokenRow.familyId,
        );
        return { ok: true, session };
      },
    );

    if (!outcome.ok) {
      throw new ApiError(outcome.status, outcome.code, outcome.message);
    }
    return outcome.session;
  }

  async logout(refreshToken: string): Promise<void> {
    const tokenHash = sha256(refreshToken);
    await revokeRefreshTokenByHash(this.pool, tokenHash, this.clock());
  }

  async changePassword(
    userId: string,
    email: string,
    currentPassword: string,
    newPassword: string,
  ): Promise<SessionResponse> {
    assertPasswordStrength(newPassword);
    const emailHash = sha256(normalizeEmail(email));
    const now = this.clock();
    const windowStart = new Date(now.getTime() - LOGIN_FAILURE_WINDOW_MS);

    const failures = await pruneAndCountLoginFailures(
      this.pool,
      emailHash,
      windowStart,
    );
    if (failures.count >= MAX_LOGIN_FAILURES) {
      throw new ApiError(
        429,
        'rate_limited',
        'Too many failed password attempts',
        computeRetryAfterSeconds(failures.oldestFailedAt, now),
      );
    }

    const user = await findUserById(this.pool, userId);
    if (!user) {
      throw new ApiError(401, 'unauthenticated', 'User not found');
    }
    if (!user.isActive) {
      throw new ApiError(403, 'account_disabled', 'Account is disabled');
    }

    const valid = await verifyPassword(currentPassword, user.passwordHash);
    if (!valid) {
      await recordLoginFailure(this.pool, emailHash, now);
      throw new ApiError(
        401,
        'invalid_credentials',
        'Current password is incorrect',
      );
    }

    await clearLoginFailures(this.pool, emailHash);
    const newHash = await hashPassword(newPassword);

    return withTransaction(this.pool, async (client) => {
      await updateUserPassword(client, user.id, newHash, now);
      await revokeAllUserRefreshTokens(client, user.id, now);
      const updatedUser: UserRecord = {
        ...user,
        passwordHash: newHash,
        updatedAt: now,
      };
      return issueSession(client, updatedUser, this.config, this.clock);
    });
  }

  async resetPassword(input: {
    email: string;
    code: string;
    newPassword: string;
  }): Promise<void> {
    assertPasswordStrength(input.newPassword);
    const email = normalizeEmail(input.email);
    const newHash = await this.hashPasswordFn(input.newPassword);
    const user = await findUserByEmail(this.pool, email);
    if (!user) {
      throw new ApiError(401, 'invalid_reset_code', 'Invalid reset code');
    }

    const now = this.clock();
    const providedHash = sha256(input.code);

    const ok = await withTransaction(this.pool, async (client) => {
      const resetRow = await findResetCodeForUpdate(client, user.id);
      if (
        !resetRow ||
        resetRow.expiresAt.getTime() <= now.getTime() ||
        resetRow.failedAttempts >= MAX_RESET_FAILURES
      ) {
        return false;
      }

      const matches =
        providedHash.length === resetRow.codeHash.length &&
        timingSafeEqual(providedHash, resetRow.codeHash);

      if (!matches) {
        await incrementResetCodeFailures(client, user.id);
        return false;
      }

      await updateUserPassword(client, user.id, newHash, now);
      await deleteResetCode(client, user.id);
      await revokeAllUserRefreshTokens(client, user.id, now);
      await clearLoginFailures(client, sha256(email));
      return true;
    });

    if (!ok) {
      throw new ApiError(401, 'invalid_reset_code', 'Invalid reset code');
    }
  }

  async patchMe(
    user: Omit<UserRecord, 'passwordHash'>,
    input: {
      fullName?: string;
      employeeId?: string;
      department?: string;
    },
  ): Promise<SerializedUser> {
    const fullName =
      input.fullName !== undefined
        ? sanitizeTextField(input.fullName, 'fullName', 100)
        : user.fullName;
    const employeeId =
      input.employeeId !== undefined
        ? sanitizeTextField(input.employeeId, 'employeeId', 50)
        : user.employeeId;
    const department =
      input.department !== undefined
        ? sanitizeTextField(input.department, 'department', 50)
        : user.department;

    const updated = await updateUserProfile(this.pool, {
      id: user.id,
      fullName,
      employeeId,
      department,
      now: this.clock(),
    });
    if (!updated) {
      throw new ApiError(401, 'unauthenticated', 'User not found');
    }
    return serializeUser(updated);
  }
}

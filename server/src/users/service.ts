import { createHash, randomInt } from 'node:crypto';
import type { Pool } from 'pg';
import type { Clock } from '../clock.js';
import { ApiError } from '../errors.js';
import { buildPage, decodeCursor, type PageResult } from '../pagination.js';
import { assertNoNullByte } from '../text.js';
import {
  listUsers,
  lockTargetAndActiveAdmins,
  type PublicUser,
  revokeUserRefreshTokens,
  updateUserRoleAndActive,
  upsertPasswordResetCode,
  userExists,
} from './repository.js';

// 31-character alphabet without look-alike characters (0, O, 1, I, L)
const RESET_CODE_ALPHABET = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
const RESET_CODE_LENGTH = 10;
const RESET_CODE_TTL_MS = 30 * 60 * 1000;

export function generateResetCode(): string {
  let code = '';
  for (let i = 0; i < RESET_CODE_LENGTH; i++) {
    code += RESET_CODE_ALPHABET[randomInt(RESET_CODE_ALPHABET.length)];
  }
  return code;
}

export class UsersService {
  constructor(
    private readonly pool: Pool,
    private readonly clock: Clock,
  ) {}

  async list(options: {
    query?: string | undefined;
    cursor?: string | undefined;
    limit?: number | undefined;
  }): Promise<PageResult<PublicUser>> {
    const limit = options.limit ?? 100;
    if (options.query !== undefined) {
      assertNoNullByte(options.query, 'query');
    }
    const decoded =
      options.cursor !== undefined
        ? decodeCursor(
            options.cursor,
            /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i,
          )
        : undefined;
    const rows = await listUsers(this.pool, {
      query: options.query,
      cursor: decoded,
      limit,
    });
    return buildPage(rows, limit, (u) => ({ key: u.fullName, id: u.id }));
  }

  async patch(
    actorId: string,
    targetId: string,
    patch: {
      role?: 'member' | 'admin' | undefined;
      isActive?: boolean | undefined;
    },
  ): Promise<PublicUser> {
    if (actorId === targetId) {
      throw new ApiError(403, 'forbidden', 'Cannot modify your own account');
    }

    const now = this.clock();
    const client = await this.pool.connect();
    try {
      await client.query('BEGIN');

      // Lock target and all active admin rows in id order in one query to prevent deadlocks
      const locked = await lockTargetAndActiveAdmins(client, targetId);
      const target = locked.find((u) => u.id === targetId);
      if (!target) {
        throw new ApiError(404, 'not_found', 'User not found');
      }
      const actor = locked.find((u) => u.id === actorId);
      if (actor?.role !== 'admin' || !actor.isActive) {
        throw new ApiError(403, 'forbidden', 'Admin access required');
      }

      const nextRole = patch.role ?? target.role;
      const nextActive = patch.isActive ?? target.isActive;

      const wasActiveAdmin = target.role === 'admin' && target.isActive;
      const willBeActiveAdmin = nextRole === 'admin' && nextActive;

      if (wasActiveAdmin && !willBeActiveAdmin) {
        const activeAdminCount = locked.filter(
          (u) => u.role === 'admin' && u.isActive,
        ).length;
        if (activeAdminCount <= 1) {
          throw new ApiError(
            409,
            'last_admin',
            'Cannot remove or deactivate the last active admin',
          );
        }
      }

      const updated = await updateUserRoleAndActive(
        client,
        targetId,
        nextRole,
        nextActive,
        now,
      );

      if (!nextActive) {
        await revokeUserRefreshTokens(client, targetId, now);
      }

      await client.query('COMMIT');
      return updated;
    } catch (err) {
      await client.query('ROLLBACK');
      throw err;
    } finally {
      client.release();
    }
  }

  async createPasswordReset(
    actorId: string,
    targetId: string,
  ): Promise<{ code: string; expiresAt: string }> {
    if (actorId === targetId) {
      throw new ApiError(
        403,
        'forbidden',
        'Cannot create a password reset code for yourself',
      );
    }

    const exists = await userExists(this.pool, targetId);
    if (!exists) {
      throw new ApiError(404, 'not_found', 'User not found');
    }

    const code = generateResetCode();
    const codeHash = createHash('sha256').update(code, 'utf8').digest();
    const expiresAt = new Date(this.clock().getTime() + RESET_CODE_TTL_MS);

    await upsertPasswordResetCode(this.pool, targetId, codeHash, expiresAt);

    return {
      code,
      expiresAt: expiresAt.toISOString(),
    };
  }
}

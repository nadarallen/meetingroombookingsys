import type { FastifyRequest, preParsingHookHandler } from 'fastify';
import type { Pool } from 'pg';
import type { Clock } from '../clock.js';
import type { Config } from '../config.js';
import { ApiError } from '../errors.js';
import { verifyAccessToken } from './jwt.js';
import { findUserById, type UserRecord } from './repository.js';

export type AuthUser = Omit<UserRecord, 'passwordHash'>;

declare module 'fastify' {
  interface FastifyRequest {
    user?: AuthUser;
  }
  interface FastifyContextConfig {
    public?: boolean;
  }
}

export interface AuthGuards {
  requireUser: preParsingHookHandler;
  requireAdmin: preParsingHookHandler;
}

function extractBearerToken(request: FastifyRequest): string {
  const header = request.headers.authorization;
  if (!header) {
    throw new ApiError(401, 'unauthenticated', 'Missing authorization header');
  }
  const spaceIndex = header.indexOf(' ');
  if (spaceIndex <= 0) {
    throw new ApiError(401, 'unauthenticated', 'Invalid authorization header');
  }
  const scheme = header.slice(0, spaceIndex);
  const token = header.slice(spaceIndex + 1).trim();
  if (scheme.toLowerCase() !== 'bearer' || token.length === 0) {
    throw new ApiError(401, 'unauthenticated', 'Invalid authorization header');
  }
  return token;
}

export function createAuthGuards(
  pool: Pool,
  config: Config,
  clock: Clock,
): AuthGuards {
  async function authenticate(request: FastifyRequest): Promise<AuthUser> {
    const token = extractBearerToken(request);
    const userId = await verifyAccessToken(token, config.jwtSecret, clock);
    const user = await findUserById(pool, userId);
    if (!user) {
      throw new ApiError(401, 'unauthenticated', 'User not found');
    }
    if (!user.isActive) {
      throw new ApiError(403, 'account_disabled', 'Account is disabled');
    }
    const { passwordHash: _, ...authUser } = user;
    request.user = authUser;
    return authUser;
  }

  const requireUser: preParsingHookHandler = async (request) => {
    await authenticate(request);
  };

  const requireAdmin: preParsingHookHandler = async (request) => {
    const user = await authenticate(request);
    if (user.role !== 'admin') {
      throw new ApiError(403, 'forbidden', 'Admin access required');
    }
  };

  return { requireUser, requireAdmin };
}

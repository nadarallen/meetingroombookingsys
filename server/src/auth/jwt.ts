import { errors, jwtVerify, SignJWT } from 'jose';
import type { Clock } from '../clock.js';
import { ApiError } from '../errors.js';

const JWT_ISSUER = 'mrbs';
const JWT_AUDIENCE = 'mrbs-app';
export const ACCESS_TOKEN_TTL_SECONDS = 15 * 60;

export interface AccessTokenResult {
  token: string;
  expiresAt: Date;
}

export async function signAccessToken(
  userId: string,
  jwtSecret: string,
  clock: Clock,
): Promise<AccessTokenResult> {
  const now = clock();
  const iat = Math.floor(now.getTime() / 1000);
  const exp = iat + ACCESS_TOKEN_TTL_SECONDS;
  const secret = new TextEncoder().encode(jwtSecret);

  const token = await new SignJWT({})
    .setProtectedHeader({ alg: 'HS256' })
    .setSubject(userId)
    .setIssuer(JWT_ISSUER)
    .setAudience(JWT_AUDIENCE)
    .setIssuedAt(iat)
    .setExpirationTime(exp)
    .sign(secret);

  return {
    token,
    expiresAt: new Date(exp * 1000),
  };
}

export async function verifyAccessToken(
  token: string,
  jwtSecret: string,
  clock: Clock,
): Promise<string> {
  const secret = new TextEncoder().encode(jwtSecret);
  try {
    const { payload } = await jwtVerify(token, secret, {
      algorithms: ['HS256'],
      issuer: JWT_ISSUER,
      audience: JWT_AUDIENCE,
      currentDate: clock(),
    });
    if (typeof payload.sub !== 'string' || payload.sub.length === 0) {
      throw new ApiError(401, 'unauthenticated', 'Invalid access token');
    }
    return payload.sub;
  } catch (err) {
    if (err instanceof ApiError) {
      throw err;
    }
    if (err instanceof errors.JWTExpired) {
      throw new ApiError(401, 'token_expired', 'Access token expired');
    }
    throw new ApiError(401, 'unauthenticated', 'Invalid access token');
  }
}

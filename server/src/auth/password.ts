import { randomBytes, scrypt, timingSafeEqual } from 'node:crypto';
import { ApiError } from '../errors.js';

const SCRYPT_N = 32768; // 2^15
const SCRYPT_R = 8;
const SCRYPT_P = 1;
const SCRYPT_KEYLEN = 32;
const SCRYPT_MAXMEM = 64 * 1024 * 1024; // 64 MiB

const MAX_CONCURRENT_SCRYPT = 4;
const MAX_QUEUED_SCRYPT = 50;

let activeScrypt = 0;
const scryptQueue: Array<() => void> = [];

function runWithScryptLimit<T>(fn: () => Promise<T>): Promise<T> {
  if (activeScrypt < MAX_CONCURRENT_SCRYPT) {
    activeScrypt++;
    return fn().finally(() => {
      activeScrypt--;
      const next = scryptQueue.shift();
      if (next) {
        next();
      }
    });
  }

  if (scryptQueue.length >= MAX_QUEUED_SCRYPT) {
    return Promise.reject(
      new ApiError(503, 'unavailable', 'Authentication service busy'),
    );
  }

  return new Promise<T>((resolve, reject) => {
    scryptQueue.push(() => {
      activeScrypt++;
      fn()
        .then(resolve, reject)
        .finally(() => {
          activeScrypt--;
          const next = scryptQueue.shift();
          if (next) {
            next();
          }
        });
    });
  });
}

function scryptAsync(
  password: string,
  salt: Buffer,
  n: number,
  r: number,
  p: number,
  keylen: number,
): Promise<Buffer> {
  return runWithScryptLimit(
    () =>
      new Promise<Buffer>((resolve, reject) => {
        scrypt(
          password,
          salt,
          keylen,
          { N: n, r, p, maxmem: SCRYPT_MAXMEM },
          (err, derivedKey) => {
            if (err) {
              reject(err);
            } else {
              resolve(derivedKey);
            }
          },
        );
      }),
  );
}

export async function hashPassword(password: string): Promise<string> {
  const salt = randomBytes(16);
  const key = await scryptAsync(
    password,
    salt,
    SCRYPT_N,
    SCRYPT_R,
    SCRYPT_P,
    SCRYPT_KEYLEN,
  );
  return `scrypt$N=${SCRYPT_N},r=${SCRYPT_R},p=${SCRYPT_P}$${salt.toString('base64url')}$${key.toString('base64url')}`;
}

export async function verifyPassword(
  password: string,
  encoded: string,
): Promise<boolean> {
  const parts = encoded.split('$');
  if (parts.length !== 4 || parts[0] !== 'scrypt') {
    return false;
  }
  const paramPart = parts[1];
  const saltPart = parts[2];
  const keyPart = parts[3];
  if (!paramPart || !saltPart || !keyPart) {
    return false;
  }

  const params = new Map<string, number>();
  for (const kv of paramPart.split(',')) {
    const [k, v] = kv.split('=');
    if (k && v) {
      const parsed = Number.parseInt(v, 10);
      if (Number.isSafeInteger(parsed) && parsed > 0) {
        params.set(k, parsed);
      }
    }
  }

  const n = params.get('N');
  const r = params.get('r');
  const p = params.get('p');
  if (!n || !r || !p) {
    return false;
  }

  const salt = Buffer.from(saltPart, 'base64url');
  const expectedKey = Buffer.from(keyPart, 'base64url');
  if (salt.length === 0 || expectedKey.length === 0) {
    return false;
  }

  const derivedKey = await scryptAsync(
    password,
    salt,
    n,
    r,
    p,
    expectedKey.length,
  );
  return (
    derivedKey.length === expectedKey.length &&
    timingSafeEqual(derivedKey, expectedKey)
  );
}

let dummyHashPromise: Promise<string> | null = null;

/**
 * Fixed-cost dummy hash used when an email is unknown so login timing
 * matches a real password check.
 */
export function getDummyPasswordHash(): Promise<string> {
  if (!dummyHashPromise) {
    dummyHashPromise = hashPassword('dummy-password-for-timing-equalization');
  }
  return dummyHashPromise;
}

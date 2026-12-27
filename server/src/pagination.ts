import { Type } from 'typebox';
import { ApiError } from './errors.js';

export interface Cursor {
  key: string;
  id: string;
}

export interface PageResult<T> {
  items: T[];
  nextCursor: string | null;
}

export const CURSOR_MAX_LENGTH = 4096;

export const CursorQueryField = Type.Optional(
  Type.String({ minLength: 1, maxLength: CURSOR_MAX_LENGTH }),
);

export const PagingQuerySchema = Type.Object(
  {
    limit: Type.Optional(Type.Integer({ minimum: 1, maximum: 200 })),
    cursor: CursorQueryField,
  },
  { additionalProperties: false },
);

export function encodeCursor(cursor: Cursor): string {
  return Buffer.from(JSON.stringify(cursor), 'utf8').toString('base64url');
}

export function decodeCursor(raw: string, idPattern?: RegExp): Cursor {
  let parsed: unknown;
  try {
    const json = Buffer.from(raw, 'base64url').toString('utf8');
    // Reject non-canonical base64url (e.g. invalid characters)
    if (Buffer.from(json, 'utf8').toString('base64url') !== raw) {
      throw new Error('Invalid base64url');
    }
    parsed = JSON.parse(json);
  } catch {
    throw new ApiError(400, 'invalid_request', 'Invalid cursor');
  }

  if (
    typeof parsed !== 'object' ||
    parsed === null ||
    Array.isArray(parsed) ||
    typeof (parsed as { key?: unknown }).key !== 'string' ||
    typeof (parsed as { id?: unknown }).id !== 'string' ||
    (parsed as { id: string }).id.length === 0
  ) {
    throw new ApiError(400, 'invalid_request', 'Invalid cursor');
  }

  const key = (parsed as { key: string }).key;
  const id = (parsed as { id: string }).id;
  if (key.includes('\u0000') || (idPattern && !idPattern.test(id))) {
    throw new ApiError(400, 'invalid_request', 'Invalid cursor');
  }

  return { key, id };
}

export function buildPage<T>(
  rows: T[],
  limit: number,
  getCursor: (item: T) => Cursor,
): PageResult<T> {
  if (rows.length > limit) {
    const items = rows.slice(0, limit);
    const last = items[items.length - 1];
    return {
      items,
      nextCursor: last ? encodeCursor(getCursor(last)) : null,
    };
  }
  return {
    items: rows,
    nextCursor: null,
  };
}

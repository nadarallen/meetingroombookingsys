import { ApiError } from './errors.js';

export interface SanitizeTextOptions {
  allowEmpty?: boolean;
  allowNewlines?: boolean;
}

/**
 * Trim and validate a text field, rejecting control characters (including NUL).
 * When allowNewlines is true, \t, \n, and \r are permitted.
 */
export function sanitizeTextField(
  value: string,
  fieldName: string,
  maxLength: number,
  options: SanitizeTextOptions = {},
): string {
  const trimmed = value.trim();
  if (
    (!options.allowEmpty && trimmed.length === 0) ||
    trimmed.length > maxLength
  ) {
    throw new ApiError(400, 'invalid_request', `Invalid ${fieldName}`);
  }
  for (let i = 0; i < trimmed.length; i++) {
    const code = trimmed.charCodeAt(i);
    if (
      options.allowNewlines &&
      (code === 0x09 || code === 0x0a || code === 0x0d)
    ) {
      continue;
    }
    if (code < 0x20 || code === 0x7f) {
      throw new ApiError(400, 'invalid_request', `Invalid ${fieldName}`);
    }
  }
  return trimmed;
}

/**
 * Reject NUL bytes (PostgreSQL text cannot store \u0000).
 */
export function assertNoNullByte(value: string, fieldName: string): void {
  if (value.includes('\u0000')) {
    throw new ApiError(400, 'invalid_request', `Invalid ${fieldName}`);
  }
}

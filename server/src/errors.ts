import type { FastifyInstance, FastifyReply, FastifyRequest } from 'fastify';

export type ErrorCode =
  | 'invalid_request'
  | 'unauthenticated'
  | 'token_expired'
  | 'invalid_credentials'
  | 'invalid_refresh_token'
  | 'invalid_reset_code'
  | 'forbidden'
  | 'account_disabled'
  | 'not_found'
  | 'room_taken'
  | 'email_taken'
  | 'id_taken'
  | 'invalid_transition'
  | 'last_admin'
  | 'too_large'
  | 'unsupported_type'
  | 'outside_hours'
  | 'too_long'
  | 'too_far_ahead'
  | 'start_in_past'
  | 'crosses_midnight'
  | 'room_inactive'
  | 'check_in_closed'
  | 'weak_password'
  | 'rate_limited'
  | 'unavailable'
  | 'internal';

export class ApiError extends Error {
  readonly status: number;
  readonly code: ErrorCode;
  readonly retryAfterSeconds?: number | undefined;

  constructor(
    status: number,
    code: ErrorCode,
    message: string,
    retryAfterSeconds?: number,
  ) {
    super(message);
    this.name = 'ApiError';
    this.status = status;
    this.code = code;
    this.retryAfterSeconds = retryAfterSeconds;
  }
}

export function errorBody(code: ErrorCode, message: string, requestId: string) {
  return {
    error: {
      code,
      message,
      requestId,
    },
  };
}

const PG_UNAVAILABLE_CODES = new Set([
  'ECONNREFUSED',
  'ECONNRESET',
  'ETIMEDOUT',
  '57P01',
  '57P02',
  '57P03',
  '08000',
  '08001',
  '08003',
  '08004',
  '08006',
]);

function isPgConnectionError(err: unknown): boolean {
  if (typeof err !== 'object' || err === null) {
    return false;
  }
  const code = (err as { code?: unknown }).code;
  return typeof code === 'string' && PG_UNAVAILABLE_CODES.has(code);
}

export function registerErrorHandler(app: FastifyInstance): void {
  app.setNotFoundHandler((request: FastifyRequest, reply: FastifyReply) => {
    return reply
      .status(404)
      .send(errorBody('not_found', 'Route not found', request.id));
  });

  app.setErrorHandler(
    (error: unknown, request: FastifyRequest, reply: FastifyReply) => {
      if (error instanceof ApiError) {
        if (error.retryAfterSeconds !== undefined) {
          reply.header('retry-after', String(error.retryAfterSeconds));
        }
        return reply
          .status(error.status)
          .send(errorBody(error.code, error.message, request.id));
      }

      const fastifyErr = error as {
        code?: string;
        statusCode?: number;
        validation?: unknown;
      };

      if (fastifyErr.validation !== undefined) {
        return reply
          .status(400)
          .send(errorBody('invalid_request', 'Invalid request', request.id));
      }

      if (
        fastifyErr.statusCode === 413 ||
        fastifyErr.code === 'FST_ERR_CTP_BODY_TOO_LARGE'
      ) {
        return reply
          .status(413)
          .send(errorBody('too_large', 'Request body too large', request.id));
      }

      if (
        fastifyErr.statusCode === 415 ||
        fastifyErr.code === 'FST_ERR_CTP_INVALID_MEDIA_TYPE'
      ) {
        return reply
          .status(415)
          .send(
            errorBody('unsupported_type', 'Unsupported media type', request.id),
          );
      }

      if (
        fastifyErr.statusCode === 429 ||
        fastifyErr.code === 'FST_ERR_RATE_LIMIT'
      ) {
        return reply
          .status(429)
          .send(errorBody('rate_limited', 'Too many requests', request.id));
      }

      if (
        fastifyErr.statusCode === 400 ||
        fastifyErr.code === 'FST_ERR_CTP_INVALID_JSON' ||
        fastifyErr.code === 'FST_ERR_CTP_EMPTY_JSON_BODY'
      ) {
        return reply
          .status(400)
          .send(errorBody('invalid_request', 'Invalid request', request.id));
      }

      if (isPgConnectionError(error)) {
        request.log.error(
          { err: error, requestId: request.id },
          'Database unavailable',
        );
        return reply
          .status(503)
          .send(errorBody('unavailable', 'Service unavailable', request.id));
      }

      request.log.error(
        { err: error, requestId: request.id },
        'Unhandled request error',
      );
      return reply
        .status(500)
        .send(errorBody('internal', 'Internal server error', request.id));
    },
  );
}

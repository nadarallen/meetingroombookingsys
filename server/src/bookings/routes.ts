import type { TypeBoxTypeProvider } from '@fastify/type-provider-typebox';
import type { FastifyInstance, FastifyRequest } from 'fastify';
import { Type } from 'typebox';
import type { AuthGuards, AuthUser } from '../auth/guard.js';
import { ApiError } from '../errors.js';
import { CursorQueryField } from '../pagination.js';
import type {
  BookingsService,
  ListBookingsInput,
  PatchBookingInput,
  PutBookingInput,
} from './service.js';

const UuidParamSchema = Type.Object(
  {
    id: Type.String({ format: 'uuid' }),
  },
  { additionalProperties: false },
);

const BookingStatusSchema = Type.Union([
  Type.Literal('pending'),
  Type.Literal('confirmed'),
  Type.Literal('rejected'),
  Type.Literal('cancelled'),
  Type.Literal('completed'),
  Type.Literal('noShow'),
]);

const ListBookingsQuerySchema = Type.Object(
  {
    limit: Type.Optional(Type.Integer({ minimum: 1, maximum: 200 })),
    cursor: CursorQueryField,
    from: Type.Optional(Type.String({ format: 'date-time' })),
    to: Type.Optional(Type.String({ format: 'date-time' })),
    roomId: Type.Optional(Type.String({ pattern: '^[A-Za-z0-9_-]{1,64}$' })),
    status: Type.Optional(BookingStatusSchema),
    mine: Type.Optional(Type.Boolean()),
  },
  { additionalProperties: false },
);

const PutBookingBodySchema = Type.Object(
  {
    roomId: Type.String({ pattern: '^[A-Za-z0-9_-]{1,64}$' }),
    startTime: Type.String({ format: 'date-time' }),
    endTime: Type.String({ format: 'date-time' }),
    title: Type.Optional(Type.Union([Type.String(), Type.Null()])),
    notes: Type.Optional(Type.Union([Type.String(), Type.Null()])),
  },
  { additionalProperties: false },
);

const PatchBookingBodySchema = Type.Object(
  {
    roomId: Type.Optional(Type.String({ pattern: '^[A-Za-z0-9_-]{1,64}$' })),
    startTime: Type.Optional(Type.String({ format: 'date-time' })),
    endTime: Type.Optional(Type.String({ format: 'date-time' })),
    title: Type.Optional(Type.Union([Type.String(), Type.Null()])),
    notes: Type.Optional(Type.Union([Type.String(), Type.Null()])),
  },
  { additionalProperties: false },
);

function requireAuthUser(request: FastifyRequest): AuthUser {
  if (!request.user) {
    throw new ApiError(401, 'unauthenticated', 'Authentication required');
  }
  return request.user;
}

export async function registerBookingRoutes(
  app: FastifyInstance,
  service: BookingsService,
  guards: AuthGuards,
): Promise<void> {
  const f = app.withTypeProvider<TypeBoxTypeProvider>();

  f.get(
    '/bookings',
    {
      preParsing: guards.requireUser,
      schema: {
        querystring: ListBookingsQuerySchema,
      },
    },
    async (request) => {
      return service.list(
        requireAuthUser(request),
        request.query as ListBookingsInput,
      );
    },
  );

  f.get(
    '/bookings/:id',
    {
      preParsing: guards.requireUser,
      schema: {
        params: UuidParamSchema,
      },
    },
    async (request) => {
      return service.getById(requireAuthUser(request), request.params.id);
    },
  );

  f.put(
    '/bookings/:id',
    {
      preParsing: guards.requireUser,
      schema: {
        params: UuidParamSchema,
        body: PutBookingBodySchema,
      },
    },
    async (request, reply) => {
      const result = await service.put(
        requireAuthUser(request),
        request.params.id,
        request.body as PutBookingInput,
      );
      return reply.status(result.created ? 201 : 200).send(result.booking);
    },
  );

  f.patch(
    '/bookings/:id',
    {
      preParsing: guards.requireUser,
      schema: {
        params: UuidParamSchema,
        body: PatchBookingBodySchema,
      },
    },
    async (request) => {
      return service.patch(
        requireAuthUser(request),
        request.params.id,
        request.body as PatchBookingInput,
      );
    },
  );

  f.post(
    '/bookings/:id/cancel',
    {
      preParsing: guards.requireUser,
      schema: {
        params: UuidParamSchema,
      },
    },
    async (request) => {
      return service.cancel(requireAuthUser(request), request.params.id);
    },
  );

  f.post(
    '/bookings/:id/check-in',
    {
      preParsing: guards.requireUser,
      schema: {
        params: UuidParamSchema,
      },
    },
    async (request) => {
      return service.checkIn(requireAuthUser(request), request.params.id);
    },
  );

  f.post(
    '/bookings/:id/approve',
    {
      preParsing: guards.requireAdmin,
      schema: {
        params: UuidParamSchema,
      },
    },
    async (request) => {
      return service.approve(requireAuthUser(request), request.params.id);
    },
  );

  f.post(
    '/bookings/:id/reject',
    {
      preParsing: guards.requireAdmin,
      schema: {
        params: UuidParamSchema,
      },
    },
    async (request) => {
      return service.reject(requireAuthUser(request), request.params.id);
    },
  );

  f.delete(
    '/bookings/:id',
    {
      preParsing: guards.requireUser,
      schema: {
        params: UuidParamSchema,
      },
    },
    async (request, reply) => {
      await service.delete(requireAuthUser(request), request.params.id);
      return reply.status(204).send();
    },
  );
}

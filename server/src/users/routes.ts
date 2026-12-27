import type { TypeBoxTypeProvider } from '@fastify/type-provider-typebox';
import type { FastifyInstance } from 'fastify';
import type { AuthGuards } from '../auth/guard.js';
import { ApiError } from '../errors.js';
import {
  ListUsersQuerySchema,
  PatchUserBodySchema,
  UserIdParamsSchema,
} from './schemas.js';
import type { UsersService } from './service.js';

export async function registerUserRoutes(
  app: FastifyInstance,
  usersService: UsersService,
  guards: AuthGuards,
): Promise<void> {
  const r = app.withTypeProvider<TypeBoxTypeProvider>();

  r.get(
    '/users',
    {
      preParsing: guards.requireAdmin,
      schema: { querystring: ListUsersQuerySchema },
    },
    async (request) => {
      return usersService.list({
        query: request.query.query,
        cursor: request.query.cursor,
        limit: request.query.limit,
      });
    },
  );

  r.patch(
    '/users/:id',
    {
      preParsing: guards.requireAdmin,
      schema: {
        params: UserIdParamsSchema,
        body: PatchUserBodySchema,
      },
    },
    async (request) => {
      if (!request.user) {
        throw new ApiError(401, 'unauthenticated', 'Missing user');
      }
      return usersService.patch(request.user.id, request.params.id, {
        role: request.body.role,
        isActive: request.body.isActive,
      });
    },
  );

  r.post(
    '/users/:id/password-reset',
    {
      preParsing: guards.requireAdmin,
      schema: { params: UserIdParamsSchema },
    },
    async (request, reply) => {
      if (!request.user) {
        throw new ApiError(401, 'unauthenticated', 'Missing user');
      }
      const result = await usersService.createPasswordReset(
        request.user.id,
        request.params.id,
      );
      return reply.status(201).send(result);
    },
  );
}

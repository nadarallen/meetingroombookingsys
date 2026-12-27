import type { TypeBoxTypeProvider } from '@fastify/type-provider-typebox';
import type { FastifyInstance } from 'fastify';
import type { AuthGuards } from '../auth/guard.js';
import { PagingQuerySchema } from '../pagination.js';
import { AmenityIdParamsSchema, PutAmenityBodySchema } from './schemas.js';
import type { AmenitiesService } from './service.js';

export async function registerAmenityRoutes(
  app: FastifyInstance,
  amenitiesService: AmenitiesService,
  guards: AuthGuards,
): Promise<void> {
  const r = app.withTypeProvider<TypeBoxTypeProvider>();

  r.get(
    '/amenities',
    {
      preParsing: guards.requireUser,
      schema: { querystring: PagingQuerySchema },
    },
    async (request) => {
      return amenitiesService.list({
        cursor: request.query.cursor,
        limit: request.query.limit,
      });
    },
  );

  r.put(
    '/amenities/:id',
    {
      preParsing: guards.requireAdmin,
      schema: {
        params: AmenityIdParamsSchema,
        body: PutAmenityBodySchema,
      },
    },
    async (request) => {
      return amenitiesService.put(request.params.id, request.body);
    },
  );

  r.delete(
    '/amenities/:id',
    {
      preParsing: guards.requireAdmin,
      schema: { params: AmenityIdParamsSchema },
    },
    async (request, reply) => {
      await amenitiesService.remove(request.params.id);
      return reply.status(204).send();
    },
  );
}

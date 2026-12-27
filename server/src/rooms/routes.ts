import type { TypeBoxTypeProvider } from '@fastify/type-provider-typebox';
import type { FastifyInstance } from 'fastify';
import type { AuthGuards } from '../auth/guard.js';
import { PagingQuerySchema } from '../pagination.js';
import {
  ImageUuidParamsSchema,
  PutRoomBodySchema,
  RoomIdParamsSchema,
} from './schemas.js';
import type { RoomsService } from './service.js';

const MAX_IMAGE_BYTES = 2 * 1024 * 1024;

export async function registerRoomRoutes(
  app: FastifyInstance,
  roomsService: RoomsService,
  guards: AuthGuards,
): Promise<void> {
  const r = app.withTypeProvider<TypeBoxTypeProvider>();

  r.get(
    '/rooms',
    {
      preParsing: guards.requireUser,
      schema: { querystring: PagingQuerySchema },
    },
    async (request) => {
      return roomsService.list({
        cursor: request.query.cursor,
        limit: request.query.limit,
      });
    },
  );

  r.put(
    '/rooms/:id',
    {
      preParsing: guards.requireAdmin,
      schema: {
        params: RoomIdParamsSchema,
        body: PutRoomBodySchema,
      },
    },
    async (request) => {
      return roomsService.put(request.params.id, request.body);
    },
  );

  r.delete(
    '/rooms/:id',
    {
      preParsing: guards.requireAdmin,
      schema: { params: RoomIdParamsSchema },
    },
    async (request, reply) => {
      await roomsService.remove(request.params.id);
      return reply.status(204).send();
    },
  );

  // Scoped sub-plugin so the raw binary parser and 2 MB limit apply only to image uploads
  await r.register(async (imgApp) => {
    imgApp.addContentTypeParser(
      '*',
      { parseAs: 'buffer', bodyLimit: MAX_IMAGE_BYTES },
      (_req, body, done) => {
        done(null, body);
      },
    );

    imgApp.withTypeProvider<TypeBoxTypeProvider>().put(
      '/rooms/:id/image',
      {
        preParsing: guards.requireAdmin,
        bodyLimit: MAX_IMAGE_BYTES,
        schema: { params: RoomIdParamsSchema },
      },
      async (request) => {
        const body = Buffer.isBuffer(request.body)
          ? request.body
          : Buffer.alloc(0);
        return roomsService.uploadImage(request.params.id, body);
      },
    );
  });

  r.get(
    '/images/:uuid',
    {
      config: { public: true },
      schema: { params: ImageUuidParamsSchema },
    },
    async (request, reply) => {
      const image = await roomsService.getImage(request.params.uuid);
      return reply
        .header('content-type', image.contentType)
        .header('cache-control', 'public, max-age=31536000, immutable')
        .header('x-content-type-options', 'nosniff')
        .header('content-disposition', 'inline')
        .header('content-security-policy', "default-src 'none'")
        .send(image.data);
    },
  );
}

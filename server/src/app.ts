import { randomUUID } from 'node:crypto';
import rateLimit from '@fastify/rate-limit';
import type { TypeBoxTypeProvider } from '@fastify/type-provider-typebox';
import { Ajv } from 'ajv';
import addFormats from 'ajv-formats';
import Fastify, { type FastifyBaseLogger, type FastifyInstance } from 'fastify';
import type { Pool } from 'pg';
import { registerAmenityRoutes } from './amenities/routes.js';
import { AmenitiesService } from './amenities/service.js';
import { createAuthGuards } from './auth/guard.js';
import { registerAuthRoutes } from './auth/routes.js';
import { AuthService } from './auth/service.js';
import { registerBookingRoutes } from './bookings/routes.js';
import { BookingsService } from './bookings/service.js';
import type { Clock } from './clock.js';
import type { Config } from './config.js';
import {
  areMigrationsCurrent,
  defaultMigrationsDir,
  loadMigrationFiles,
} from './db/migrate.js';
import { errorBody, registerErrorHandler } from './errors.js';
import { registerRoomRoutes } from './rooms/routes.js';
import { RoomsService } from './rooms/service.js';
import { registerSettingsRoutes } from './settings/routes.js';
import { SettingsService } from './settings/service.js';
import { registerUserRoutes } from './users/routes.js';
import { UsersService } from './users/service.js';

export interface BuildAppOptions {
  config: Config;
  pool: Pool;
  clock: Clock;
  logger?: boolean | FastifyBaseLogger;
}

export async function buildApp(
  options: BuildAppOptions,
): Promise<FastifyInstance> {
  const { config, pool, clock, logger } = options;

  const expectedMigrations = await loadMigrationFiles(defaultMigrationsDir());

  const bodyAjv = new Ajv({
    removeAdditional: false,
    coerceTypes: false,
  });
  addFormats.default(bodyAjv);
  const queryAjv = new Ajv({
    removeAdditional: false,
    coerceTypes: true,
  });
  addFormats.default(queryAjv);

  const app = Fastify({
    ...(typeof logger === 'boolean'
      ? { logger }
      : logger !== undefined
        ? { loggerInstance: logger }
        : { logger: { level: config.logLevel } }),
    bodyLimit: 64 * 1024,
    trustProxy:
      config.trustProxyHops === 0
        ? false
        : (_address: string, hop: number) => hop < config.trustProxyHops,
    genReqId: () => randomUUID(),
    requestIdHeader: false,
  }).withTypeProvider<TypeBoxTypeProvider>();

  app.setValidatorCompiler(({ schema, httpPart }) => {
    return httpPart === 'querystring' || httpPart === 'params'
      ? queryAjv.compile(schema)
      : bodyAjv.compile(schema);
  });

  await app.register(rateLimit, {
    max: config.rateLimitPerMinute,
    timeWindow: '1 minute',
  });

  app.addHook('onSend', async (request, reply) => {
    reply.header('x-request-id', request.id);
    if (!reply.hasHeader('cache-control')) {
      reply.header('cache-control', 'no-store');
    }
    reply.header('x-content-type-options', 'nosniff');
  });

  registerErrorHandler(app);

  const guards = createAuthGuards(pool, config, clock);
  const authService = new AuthService(pool, config, clock);
  const usersService = new UsersService(pool, clock);
  const amenitiesService = new AmenitiesService(pool, clock);
  const roomsService = new RoomsService(pool, clock);
  const settingsService = new SettingsService(pool, clock);
  const bookingsService = new BookingsService(pool, clock);

  app.addHook('onRoute', (routeOptions) => {
    if (!routeOptions.url.startsWith('/v1')) {
      return;
    }
    if (routeOptions.config?.public === true) {
      return;
    }
    const handlers = Array.isArray(routeOptions.preParsing)
      ? routeOptions.preParsing
      : routeOptions.preParsing
        ? [routeOptions.preParsing]
        : [];
    const hasGuard = handlers.some(
      (h) => h === guards.requireUser || h === guards.requireAdmin,
    );
    if (!hasGuard) {
      throw new Error(
        `Route ${String(routeOptions.method)} ${routeOptions.url} under /v1 must declare public or an auth guard`,
      );
    }
  });

  await app.register(
    async (v1) => {
      await registerAuthRoutes(v1, authService, guards);
      await registerUserRoutes(v1, usersService, guards);
      await registerAmenityRoutes(v1, amenitiesService, guards);
      await registerRoomRoutes(v1, roomsService, guards);
      await registerSettingsRoutes(v1, settingsService, guards);
      await registerBookingRoutes(v1, bookingsService, guards);
    },
    { prefix: '/v1' },
  );

  app.get('/healthz', { config: { rateLimit: false } }, async () => {
    return { status: 'ok' };
  });

  app.get(
    '/readyz',
    { config: { rateLimit: false } },
    async (request, reply) => {
      try {
        await pool.query('SELECT 1');
        const current = await areMigrationsCurrent(pool, expectedMigrations);
        if (!current) {
          return reply
            .status(503)
            .send(
              errorBody('unavailable', 'Migrations not current', request.id),
            );
        }
        return { status: 'ok' };
      } catch {
        return reply
          .status(503)
          .send(errorBody('unavailable', 'Service not ready', request.id));
      }
    },
  );

  return app;
}

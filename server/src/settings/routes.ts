import type { TypeBoxTypeProvider } from '@fastify/type-provider-typebox';
import type { FastifyInstance } from 'fastify';
import type { AuthGuards } from '../auth/guard.js';
import { PutSettingsBodySchema } from './schemas.js';
import type { SettingsService } from './service.js';

export async function registerSettingsRoutes(
  app: FastifyInstance,
  settingsService: SettingsService,
  guards: AuthGuards,
): Promise<void> {
  const r = app.withTypeProvider<TypeBoxTypeProvider>();

  r.get(
    '/settings',
    {
      preParsing: guards.requireUser,
    },
    async () => {
      return settingsService.get();
    },
  );

  r.put(
    '/settings',
    {
      preParsing: guards.requireAdmin,
      schema: { body: PutSettingsBodySchema },
    },
    async (request) => {
      return settingsService.put(request.body);
    },
  );
}

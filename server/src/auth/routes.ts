import type { TypeBoxTypeProvider } from '@fastify/type-provider-typebox';
import type { FastifyInstance } from 'fastify';
import { ApiError } from '../errors.js';
import type { AuthGuards } from './guard.js';
import type { UserRecord } from './repository.js';
import {
  ChangePasswordBodySchema,
  LoginBodySchema,
  LogoutBodySchema,
  PasswordResetBodySchema,
  PatchMeBodySchema,
  RefreshBodySchema,
  RegisterBodySchema,
} from './schemas.js';
import { type AuthService, serializeUser } from './service.js';

const STRICT_RATE_LIMIT = { max: 20, timeWindow: '1 minute' };

export async function registerAuthRoutes(
  rawApp: FastifyInstance,
  authService: AuthService,
  guards: AuthGuards,
): Promise<void> {
  const app = rawApp.withTypeProvider<TypeBoxTypeProvider>();
  app.post(
    '/auth/register',
    {
      config: { public: true, rateLimit: STRICT_RATE_LIMIT },
      schema: { body: RegisterBodySchema },
    },
    async (request, reply) => {
      const session = await authService.register(request.body);
      return reply.status(201).send(session);
    },
  );

  app.post(
    '/auth/login',
    {
      config: { public: true, rateLimit: STRICT_RATE_LIMIT },
      schema: { body: LoginBodySchema },
    },
    async (request) => {
      return authService.login(request.body);
    },
  );

  app.post(
    '/auth/refresh',
    {
      config: { public: true, rateLimit: STRICT_RATE_LIMIT },
      schema: { body: RefreshBodySchema },
    },
    async (request) => {
      return authService.refresh(request.body.refreshToken);
    },
  );

  app.post(
    '/auth/logout',
    {
      config: { public: true },
      schema: { body: LogoutBodySchema },
    },
    async (request, reply) => {
      await authService.logout(request.body.refreshToken);
      return reply.status(204).send();
    },
  );

  app.post(
    '/auth/password',
    {
      config: { rateLimit: STRICT_RATE_LIMIT },
      preParsing: [guards.requireUser],
      schema: { body: ChangePasswordBodySchema },
    },
    async (request) => {
      const user = request.user;
      if (!user) {
        throw new ApiError(401, 'unauthenticated', 'Unauthenticated');
      }
      return authService.changePassword(
        user.id,
        user.email,
        request.body.currentPassword,
        request.body.newPassword,
      );
    },
  );

  app.post(
    '/auth/password-reset',
    {
      config: { public: true, rateLimit: STRICT_RATE_LIMIT },
      schema: { body: PasswordResetBodySchema },
    },
    async (request, reply) => {
      await authService.resetPassword(request.body);
      return reply.status(204).send();
    },
  );

  app.get(
    '/me',
    {
      preParsing: [guards.requireUser],
    },
    async (request) => {
      return serializeUser(request.user as UserRecord);
    },
  );

  app.patch(
    '/me',
    {
      preParsing: [guards.requireUser],
      schema: { body: PatchMeBodySchema },
    },
    async (request) => {
      const body: {
        fullName?: string;
        employeeId?: string;
        department?: string;
      } = {};
      if (request.body.fullName !== undefined) {
        body.fullName = request.body.fullName;
      }
      if (request.body.employeeId !== undefined) {
        body.employeeId = request.body.employeeId;
      }
      if (request.body.department !== undefined) {
        body.department = request.body.department;
      }
      const user = request.user;
      if (!user) {
        throw new ApiError(401, 'unauthenticated', 'Unauthenticated');
      }
      return authService.patchMe(user, body);
    },
  );
}

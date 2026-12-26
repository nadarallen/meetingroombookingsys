import { randomUUID } from "node:crypto";
import rateLimit from "@fastify/rate-limit";
import type { TypeBoxTypeProvider } from "@fastify/type-provider-typebox";
import { Ajv } from "ajv";
import Fastify, { type FastifyBaseLogger, type FastifyInstance } from "fastify";
import type { Pool } from "pg";
import type { Clock } from "./clock.js";
import type { Config } from "./config.js";
import {
	areMigrationsCurrent,
	defaultMigrationsDir,
	loadMigrationFiles,
} from "./db/migrate.js";
import { errorBody, registerErrorHandler } from "./errors.js";

export interface BuildAppOptions {
	config: Config;
	pool: Pool;
	clock: Clock;
	logger?: boolean | FastifyBaseLogger;
}

export async function buildApp(
	options: BuildAppOptions,
): Promise<FastifyInstance> {
	const { config, pool, logger } = options;

	const expectedMigrations = await loadMigrationFiles(defaultMigrationsDir());

	const bodyAjv = new Ajv({
		removeAdditional: false,
		coerceTypes: false,
		allErrors: true,
	});
	const queryAjv = new Ajv({
		removeAdditional: false,
		coerceTypes: true,
		allErrors: true,
	});

	const app = Fastify({
		logger:
			logger !== undefined
				? logger
				: {
						level: config.logLevel,
					},
		bodyLimit: 64 * 1024,
		trustProxy:
			config.trustProxyHops === 0
				? false
				: (_address: string, hop: number) => hop < config.trustProxyHops,
		genReqId: () => randomUUID(),
		requestIdHeader: false,
	}).withTypeProvider<TypeBoxTypeProvider>();

	app.setValidatorCompiler(({ schema, httpPart }) => {
		return httpPart === "querystring" || httpPart === "params"
			? queryAjv.compile(schema)
			: bodyAjv.compile(schema);
	});

	await app.register(rateLimit, {
		max: config.rateLimitPerMinute,
		timeWindow: "1 minute",
	});

	app.addHook("onSend", async (request, reply) => {
		reply.header("x-request-id", request.id);
		reply.header("cache-control", "no-store");
		reply.header("x-content-type-options", "nosniff");
	});

	registerErrorHandler(app);

	app.get("/healthz", { config: { rateLimit: false } }, async () => {
		return { status: "ok" };
	});

	app.get(
		"/readyz",
		{ config: { rateLimit: false } },
		async (request, reply) => {
			try {
				await pool.query("SELECT 1");
				const current = await areMigrationsCurrent(pool, expectedMigrations);
				if (!current) {
					return reply
						.status(503)
						.send(
							errorBody("unavailable", "Migrations not current", request.id),
						);
				}
				return { status: "ok" };
			} catch {
				return reply
					.status(503)
					.send(errorBody("unavailable", "Service not ready", request.id));
			}
		},
	);

	return app;
}

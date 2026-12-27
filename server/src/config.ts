const LOG_LEVELS = [
  'fatal',
  'error',
  'warn',
  'info',
  'debug',
  'trace',
  'silent',
] as const;

export type LogLevel = (typeof LOG_LEVELS)[number];

export interface Config {
  databaseUrl: string;
  jwtSecret: string;
  port: number;
  host: string;
  logLevel: LogLevel;
  dbPoolMax: number;
  trustProxyHops: number;
  shutdownTimeoutMs: number;
  rateLimitPerMinute: number;
  migrateOnStart: boolean;
  jobsEnabled: boolean;
}

function parseIntInRange(
  raw: string | undefined,
  defaultValue: number,
  min: number,
  max: number,
): number | null {
  if (raw === undefined || raw === '') {
    return defaultValue;
  }
  if (!/^-?\d+$/.test(raw)) {
    return null;
  }
  const value = Number.parseInt(raw, 10);
  if (!Number.isSafeInteger(value) || value < min || value > max) {
    return null;
  }
  return value;
}

export function loadConfig(env: NodeJS.ProcessEnv = process.env): Config {
  const invalid: string[] = [];

  const databaseUrl = env.DATABASE_URL?.trim() ?? '';
  if (databaseUrl.length === 0) {
    invalid.push('DATABASE_URL');
  }

  const jwtSecret = env.JWT_SECRET ?? '';
  if (Buffer.byteLength(jwtSecret, 'utf8') < 32) {
    invalid.push('JWT_SECRET');
  }

  const port = parseIntInRange(env.PORT, 8080, 1, 65535);
  if (port === null) {
    invalid.push('PORT');
  }

  const host = (env.HOST ?? '127.0.0.1').trim();
  if (host.length === 0) {
    invalid.push('HOST');
  }

  const rawLogLevel = env.LOG_LEVEL ?? 'info';
  const logLevel = LOG_LEVELS.includes(rawLogLevel as LogLevel)
    ? (rawLogLevel as LogLevel)
    : null;
  if (logLevel === null) {
    invalid.push('LOG_LEVEL');
  }

  const dbPoolMax = parseIntInRange(env.DB_POOL_MAX, 10, 1, 1000);
  if (dbPoolMax === null) {
    invalid.push('DB_POOL_MAX');
  }

  const trustProxyHops = parseIntInRange(env.TRUST_PROXY_HOPS, 0, 0, 100);
  if (trustProxyHops === null) {
    invalid.push('TRUST_PROXY_HOPS');
  }

  const shutdownTimeoutMs = parseIntInRange(
    env.SHUTDOWN_TIMEOUT_MS,
    10000,
    1,
    300000,
  );
  if (shutdownTimeoutMs === null) {
    invalid.push('SHUTDOWN_TIMEOUT_MS');
  }

  const rateLimitPerMinute = parseIntInRange(
    env.RATE_LIMIT_PER_MINUTE,
    300,
    1,
    1000000,
  );
  if (rateLimitPerMinute === null) {
    invalid.push('RATE_LIMIT_PER_MINUTE');
  }

  const rawMigrate = env.MIGRATE_ON_START ?? 'false';
  let migrateOnStart = false;
  if (rawMigrate === 'true') {
    migrateOnStart = true;
  } else if (rawMigrate !== 'false' && rawMigrate !== '') {
    invalid.push('MIGRATE_ON_START');
  }

  const rawJobsEnabled = env.JOBS_ENABLED ?? 'true';
  let jobsEnabled = true;
  if (rawJobsEnabled === 'false') {
    jobsEnabled = false;
  } else if (rawJobsEnabled !== 'true' && rawJobsEnabled !== '') {
    invalid.push('JOBS_ENABLED');
  }

  if (invalid.length > 0) {
    throw new Error(
      `Invalid or missing environment configuration: ${invalid.join(', ')}`,
    );
  }

  return {
    databaseUrl,
    jwtSecret,
    port: port as number,
    host,
    logLevel: logLevel as LogLevel,
    dbPoolMax: dbPoolMax as number,
    trustProxyHops: trustProxyHops as number,
    shutdownTimeoutMs: shutdownTimeoutMs as number,
    rateLimitPerMinute: rateLimitPerMinute as number,
    migrateOnStart,
    jobsEnabled,
  };
}

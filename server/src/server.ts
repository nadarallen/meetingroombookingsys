import { buildApp } from './app.js';
import { systemClock } from './clock.js';
import { loadConfig } from './config.js';
import { migrate } from './db/migrate.js';
import { createPool } from './db/pool.js';
import {
  type LifecycleJobHandle,
  startBookingLifecycleJob,
} from './jobs/booking-lifecycle.js';

async function main(): Promise<void> {
  const config = loadConfig();
  const pool = createPool(config);

  if (config.migrateOnStart) {
    await migrate(pool);
  }

  const app = await buildApp({
    config,
    pool,
    clock: systemClock,
  });

  let lifecycleJob: LifecycleJobHandle | null = null;
  if (config.jobsEnabled) {
    lifecycleJob = startBookingLifecycleJob(pool, systemClock, app.log);
  }

  let shuttingDown = false;
  const shutdown = async (signal: string): Promise<void> => {
    if (shuttingDown) {
      return;
    }
    shuttingDown = true;
    app.log.info({ signal }, 'Shutting down');

    const timer = setTimeout(() => {
      app.log.error('Graceful shutdown timed out, forcing exit');
      process.exit(1);
    }, config.shutdownTimeoutMs);
    timer.unref();

    try {
      await app.close();
      if (lifecycleJob !== null) {
        await lifecycleJob.stop();
      }
      await pool.end();
      clearTimeout(timer);
      process.exit(0);
    } catch (err) {
      app.log.error({ err }, 'Error during shutdown');
      process.exit(1);
    }
  };

  process.on('SIGTERM', () => void shutdown('SIGTERM'));
  process.on('SIGINT', () => void shutdown('SIGINT'));

  await app.listen({ host: config.host, port: config.port });
}

main().catch((err) => {
  console.error(err instanceof Error ? err.message : String(err));
  process.exit(1);
});

import { Pool } from 'pg';
import { promoteUserToAdminByEmail } from '../users/repository.js';

async function main(): Promise<void> {
  const rawEmail = process.argv[2];
  if (!rawEmail || rawEmail.trim().length === 0) {
    console.error('Usage: npm run make-admin -- <email>');
    process.exitCode = 1;
    return;
  }

  const databaseUrl = process.env.DATABASE_URL;
  if (!databaseUrl) {
    console.error('DATABASE_URL is required');
    process.exitCode = 1;
    return;
  }

  const email = rawEmail.trim().toLowerCase();
  const pool = new Pool({ connectionString: databaseUrl, max: 2 });
  try {
    const userId = await promoteUserToAdminByEmail(pool, email, new Date());
    if (!userId) {
      console.error('No active user found for that email');
      process.exitCode = 1;
      return;
    }
    console.log(`Promoted user ${userId} to admin`);
  } finally {
    await pool.end();
  }
}

main().catch((err: unknown) => {
  console.error(err instanceof Error ? err.message : 'Failed to promote user');
  process.exitCode = 1;
});

// Minimal forward-only SQL migration runner. Runs as the OWNER role (never the app role).
// Usage: node db/migrate.mjs [--database NAME] [--create]
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { Client } = require('pg');
const root = join(dirname(fileURLToPath(import.meta.url)), '..');

function loadEnv() {
  const p = join(root, '.env');
  if (!existsSync(p)) return;
  for (const line of readFileSync(p, 'utf8').split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*)\s*$/);
    if (m && !(m[1] in process.env)) process.env[m[1]] = m[2];
  }
}
loadEnv();

const args = process.argv.slice(2);
const dbIdx = args.indexOf('--database');
const database = dbIdx >= 0 ? args[dbIdx + 1] : process.env.PG_DATABASE ?? 'crm_dev';
const create = args.includes('--create');

const base = {
  host: process.env.PG_HOST ?? '127.0.0.1',
  port: Number(process.env.PG_PORT ?? 5432),
  user: process.env.PG_OWNER_USER ?? 'crm_owner',
  password: process.env.PG_OWNER_PASSWORD,
};
if (!base.password) throw new Error('PG_OWNER_PASSWORD is not set');
if (!/^[a-z0-9_]+$/.test(database)) throw new Error('invalid database name');

if (create) {
  const admin = new Client({ ...base, database: 'postgres' });
  await admin.connect();
  const { rowCount } = await admin.query('SELECT 1 FROM pg_database WHERE datname = $1', [database]);
  if (!rowCount) await admin.query(`CREATE DATABASE ${database}`);
  await admin.end();
}

const client = new Client({ ...base, database });
await client.connect();
await client.query(`CREATE TABLE IF NOT EXISTS schema_migrations (
  name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())`);
const done = new Set((await client.query('SELECT name FROM schema_migrations')).rows.map((r) => r.name));

const dir = join(root, 'db', 'migrations');
for (const file of readdirSync(dir).filter((f) => f.endsWith('.sql')).sort()) {
  if (done.has(file)) continue;
  console.log(`applying ${file}`);
  try {
    await client.query('BEGIN');
    await client.query(readFileSync(join(dir, file), 'utf8'));
    await client.query('INSERT INTO schema_migrations (name) VALUES ($1)', [file]);
    await client.query('COMMIT');
  } catch (e) {
    await client.query('ROLLBACK');
    console.error(`FAILED ${file}: ${e.message}`);
    process.exit(1);
  }
}

// App role credentials + connect privilege (idempotent).
const appPw = process.env.PG_APP_PASSWORD;
if (!appPw) throw new Error('PG_APP_PASSWORD is not set');
await client.query(`ALTER ROLE crm_app PASSWORD ${client.escapeLiteral(appPw)}`);
await client.query(`GRANT CONNECT ON DATABASE ${database} TO crm_app`);
await client.end();
console.log(`migrations up to date on ${database}`);

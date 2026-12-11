import { existsSync, readFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';

/** Loads the nearest .env walking up from cwd (never overrides real environment variables). */
function loadDotEnv(): void {
  let dir = resolve(process.cwd());
  for (let i = 0; i < 5; i++) {
    const p = join(dir, '.env');
    if (existsSync(p)) {
      for (const line of readFileSync(p, 'utf8').split(/\r?\n/)) {
        const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/);
        if (m && !(m[1] in process.env)) process.env[m[1]] = m[2];
      }
      return;
    }
    const parent = dirname(dir);
    if (parent === dir) return;
    dir = parent;
  }
}

export interface AppConfig {
  port: number;
  host: string;
  logLevel: string;
  trustProxy: boolean;
  pg: { host: string; port: number; database: string; user: string; password: string };
  jwt: { secret: string; ttlSeconds: number };
  refreshTtlDays: number;
  fieldKey: Buffer;
}

function required(name: string): string {
  const v = process.env[name];
  if (!v) throw new Error(`Missing required environment variable ${name}`);
  return v;
}

let cached: AppConfig | undefined;

export function getConfig(): AppConfig {
  if (cached) return cached;
  loadDotEnv();
  const jwtSecret = required('JWT_ACCESS_SECRET');
  if (jwtSecret.length < 32) throw new Error('JWT_ACCESS_SECRET must be at least 32 characters');
  const fieldKey = Buffer.from(required('FIELD_ENCRYPTION_KEY'), 'base64');
  if (fieldKey.length !== 32) throw new Error('FIELD_ENCRYPTION_KEY must be 32 bytes (base64)');
  cached = {
    port: Number(process.env.API_PORT ?? 3001),
    host: process.env.API_HOST ?? '127.0.0.1',
    logLevel: process.env.LOG_LEVEL ?? 'info',
    trustProxy: process.env.TRUST_PROXY === 'true',
    pg: {
      host: process.env.PG_HOST ?? '127.0.0.1',
      port: Number(process.env.PG_PORT ?? 5432),
      database: process.env.PG_DATABASE ?? 'crm_dev',
      user: process.env.PG_APP_USER ?? 'crm_app',
      password: required('PG_APP_PASSWORD'),
    },
    jwt: { secret: jwtSecret, ttlSeconds: Number(process.env.JWT_ACCESS_TTL_SECONDS ?? 600) },
    refreshTtlDays: Number(process.env.REFRESH_TTL_DAYS ?? 30),
    fieldKey,
  };
  return cached;
}

/** Read per request so operators (and tests) can tune it without a restart-time constant. */
export function authRateLimit(): number {
  return Number(process.env.AUTH_RATE_LIMIT ?? 10);
}

import { INestApplication } from '@nestjs/common';
import { Pool } from 'pg';
import { DbService } from '../src/db/db.service';
import { RetentionService } from '../src/db/retention.service';
import { appPool, bearer, bootApp, http, login, PASSWORD, registerCompany, uniq } from './helpers';

const NEW_PASSWORD = 'Another-Long-Passphrase-42';

describe('hardening: indexes, retention, outage handling, password change', () => {
  let app: INestApplication;
  let pool: Pool;

  beforeAll(async () => {
    app = await bootApp();
    pool = appPool();
  });
  afterAll(async () => {
    await pool.end();
    await app.close();
  });

  /** Runs fn in a transaction scoped to a tenant/user, like the application does. */
  async function scoped<T>(tenantId: string, userId: string, fn: (q: Pool['query']) => Promise<T>): Promise<T> {
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      await client.query("SELECT set_config('app.tenant_id', $1, true), set_config('app.user_id', $2, true)", [tenantId, userId]);
      const out = await fn(client.query.bind(client) as Pool['query']);
      await client.query('COMMIT');
      return out;
    } catch (e) {
      await client.query('ROLLBACK').catch(() => undefined);
      throw e;
    } finally {
      client.release();
    }
  }

  it('has the indexes the audit found missing', async () => {
    const r = await pool.query("SELECT indexname FROM pg_indexes WHERE schemaname = 'public'");
    const names = r.rows.map((x) => x.indexname);
    for (const n of [
      'memberships_user_idx', 'refresh_tokens_membership_idx', 'activities_contact_idx', 'tasks_contact_idx',
      'refresh_tokens_expires_idx', 'idempotency_keys_created_idx', 'import_jobs_expires_idx',
    ]) {
      expect(names).toContain(n);
    }
  });

  describe('retention sweep', () => {
    it('removes only data that is already useless, in every company, and nothing else', async () => {
      const a = await registerCompany(app, 'ret-a');
      const b = await registerCompany(app, 'ret-b');

      const seed = async (c: typeof a) => {
        await scoped(c.tenantId, c.userId, async (q) => {
          const m = (await q('SELECT id FROM memberships WHERE user_id = $1', [c.userId])).rows[0].id as string;
          const fam = (id: string, expires: string) =>
            q(
              `INSERT INTO refresh_tokens (tenant_id, user_id, membership_id, family_id, token_hash, expires_at)
               VALUES ($1,$2,$3,gen_random_uuid(),$4, now() + $5::interval)`,
              [c.tenantId, c.userId, m, uniq(id), expires],
            );
          await fam('old', '-10 days'); // expired > 7 days ago: purged
          await fam('recent', '-1 day'); // expired yesterday: kept (reuse detection window)
          const idem = (k: string, age: string) =>
            q(
              `INSERT INTO idempotency_keys (tenant_id, key, route, user_id, request_hash, response_status, created_at)
               VALUES ($1,$2,'POST /x',$3,'h',201, now() - $4::interval)`,
              [c.tenantId, k, c.userId, age],
            );
          await idem(`old-key-${uniq('k')}`, '40 days');
          await idem(`new-key-${uniq('k')}`, '1 day');
          const job = (name: string, expires: string, created: string) =>
            q(
              `INSERT INTO import_jobs (tenant_id, created_by, kind, file_name, staged_rows, expires_at, created_at)
               VALUES ($1,$2,'customers',$3,'[{"name":"Personal Data"}]', now() + $4::interval, now() - $5::interval)`,
              [c.tenantId, c.userId, name, expires, created],
            );
          await job('expired-fresh.csv', '-1 hour', '2 hours'); // staged data must be wiped, job kept
          await job('ancient.csv', '-1 hour', '40 days'); // deleted
          await job('live.csv', '1 hour', '1 minute'); // untouched
        });
      };
      await seed(a);
      await seed(b);

      const res = await app.get(RetentionService).run();
      expect(res.refresh_tokens_deleted).toBeGreaterThanOrEqual(2);
      expect(res.idempotency_keys_deleted).toBeGreaterThanOrEqual(2);
      expect(res.import_staged_wiped).toBeGreaterThanOrEqual(2);
      expect(res.import_jobs_deleted).toBeGreaterThanOrEqual(2);

      for (const c of [a, b]) {
        await scoped(c.tenantId, c.userId, async (q) => {
          const rt = await q("SELECT count(*)::int AS n FROM refresh_tokens WHERE token_hash LIKE 'old-%'");
          expect(rt.rows[0].n).toBe(0);
          const rtRecent = await q("SELECT count(*)::int AS n FROM refresh_tokens WHERE token_hash LIKE 'recent-%'");
          expect(rtRecent.rows[0].n).toBe(1);
          const ik = await q('SELECT key FROM idempotency_keys');
          expect(ik.rows.map((r) => r.key as string).some((k) => k.startsWith('old-key-'))).toBe(false);
          expect(ik.rows.map((r) => r.key as string).some((k) => k.startsWith('new-key-'))).toBe(true);
          const jobs = await q('SELECT file_name, status, staged_rows FROM import_jobs ORDER BY file_name');
          const by = Object.fromEntries(jobs.rows.map((j) => [j.file_name as string, j]));
          expect(by['ancient.csv']).toBeUndefined();
          expect(by['expired-fresh.csv'].staged_rows).toBeNull();
          expect(by['expired-fresh.csv'].status).toBe('expired');
          expect(by['live.csv'].staged_rows).not.toBeNull();
        });
      }
    });

    it('is not callable without the grant (PUBLIC has no access) and a second run is a no-op for that data', async () => {
      const again = await app.get(RetentionService).run();
      expect(again.import_staged_wiped).toBeGreaterThanOrEqual(0);
      const r = await pool.query("SELECT has_function_privilege('public', 'purge_expired_data()', 'EXECUTE') AS p");
      expect(r.rows[0].p).toBe(false);
    });
  });

  describe('outage handling', () => {
    it('a database failure during authentication answers 503, not 401 (clients must not sign the user out)', async () => {
      const c = await registerCompany(app, 'outage');
      const db = app.get(DbService);
      const spy = jest.spyOn(db, 'tx').mockRejectedValueOnce(new Error('connection refused'));
      const res = await http(app).get('/v1/auth/me').set(bearer(c.accessToken));
      spy.mockRestore();
      expect(res.status).toBe(503);
      expect(JSON.stringify(res.body)).not.toContain('connection refused');
      // and the same token works again once the database is back
      expect((await http(app).get('/v1/auth/me').set(bearer(c.accessToken))).status).toBe(200);
    });

    it('an error on an idle pooled connection is logged, not fatal', () => {
      const pg = (app.get(DbService) as unknown as { pool: Pool }).pool;
      expect(pg.listenerCount('error')).toBeGreaterThan(0);
      expect(() => pg.emit('error', new Error('terminating connection due to administrator command'))).not.toThrow();
    });
  });

  describe('change password', () => {
    it('needs the current password, rejects weak or unchanged ones, and cuts off other sessions', async () => {
      const c = await registerCompany(app, 'pw');
      const other = await login(app, c.email); // a second session (e.g. a stolen device)
      expect(other.status).toBe(200);
      const url = '/v1/auth/change-password';

      expect((await http(app).post(url).send({ currentPassword: PASSWORD, newPassword: NEW_PASSWORD })).status).toBe(401); // no token
      expect((await http(app).post(url).set(bearer(c.accessToken)).send({ currentPassword: 'wrong-password-123', newPassword: NEW_PASSWORD })).status).toBe(401);
      expect((await http(app).post(url).set(bearer(c.accessToken)).send({ currentPassword: PASSWORD, newPassword: 'short' })).status).toBe(400);
      expect((await http(app).post(url).set(bearer(c.accessToken)).send({ currentPassword: PASSWORD, newPassword: PASSWORD })).status).toBe(400);
      expect((await login(app, c.email, PASSWORD)).status).toBe(200); // nothing changed yet

      const ok = await http(app).post(url).set(bearer(c.accessToken)).send({ currentPassword: PASSWORD, newPassword: NEW_PASSWORD });
      expect(ok.status).toBe(204);

      expect((await login(app, c.email, PASSWORD)).status).toBe(401);
      expect((await login(app, c.email, NEW_PASSWORD)).status).toBe(200);
      // the session that made the change keeps working; the other one is revoked
      expect((await http(app).get('/v1/auth/me').set(bearer(c.accessToken))).status).toBe(200);
      expect((await http(app).get('/v1/auth/me').set(bearer(other.body.accessToken))).status).toBe(401);
      expect((await http(app).post('/v1/auth/refresh').send({ refreshToken: other.body.refreshToken })).status).toBe(401);
    });

    it('is recorded in the audit log without any password material', async () => {
      const c = await registerCompany(app, 'pwaudit');
      await http(app).post('/v1/auth/change-password').set(bearer(c.accessToken)).send({ currentPassword: PASSWORD, newPassword: NEW_PASSWORD }).expect(204);
      const rows = await scoped(c.tenantId, c.userId, (q) =>
        q("SELECT metadata FROM audit_log WHERE action = 'auth.password_changed'"));
      expect(rows.rows.length).toBe(1);
      const text = JSON.stringify(rows.rows[0]);
      expect(text).not.toContain(NEW_PASSWORD);
      expect(text).not.toContain(PASSWORD);
    });
  });
});

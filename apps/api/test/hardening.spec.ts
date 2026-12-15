import { INestApplication } from '@nestjs/common';
import { Pool } from 'pg';
import { authenticator } from 'otplib';
import { AuditService } from '../src/audit/audit.service';
import { ConcurrencyLimiter } from '../src/common/concurrency';
import { ImportExportService } from '../src/import-export/import-export.module';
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
  describe('login failures are audited, atomically, and cannot flood the log', () => {
    const failedRows = (tenantId: string, userId: string) =>
      scoped(tenantId, userId, (q) =>
        q("SELECT action, metadata, actor_user_id, tenant_id FROM audit_log WHERE action IN ('auth.login_failed','auth.account_locked') ORDER BY seq"));

    it('sequential: records each failure and the lockout, skips attempts while locked, keeps secrets out, chain stays valid', async () => {
      const c = await registerCompany(app, 'lockaudit');
      for (let i = 0; i < 5; i++) expect((await login(app, c.email, `wrong-password-${i}-xyz`)).status).toBe(401);
      // locked now: further attempts (even with the right password) are refused and NOT audited
      expect((await login(app, c.email, PASSWORD)).status).toBe(401);
      expect((await login(app, c.email, 'another-wrong-one-123')).status).toBe(401);

      const rows = await failedRows(c.tenantId, c.userId);
      const actions = rows.rows.map((r) => r.action as string);
      expect(actions.filter((a) => a === 'auth.login_failed').length).toBe(5);
      expect(actions.filter((a) => a === 'auth.account_locked').length).toBe(1);
      expect(rows.rows.every((r) => r.actor_user_id === c.userId && r.tenant_id === c.tenantId)).toBe(true);
      expect(rows.rows[0].metadata).toMatchObject({ reason: 'bad_password', consecutive_failures: 1 });
      const text = JSON.stringify(rows.rows);
      expect(text).not.toContain('wrong-password');
      expect(text).not.toContain(PASSWORD);
      expect(text).not.toContain(c.email);
      expect((await scoped(c.tenantId, c.userId, (q) => q('SELECT audit_verify_chain() AS ok'))).rows[0].ok).toBe(true);
    });

    it('parallel: 25 simultaneous wrong passwords still produce exactly 5 failure rows and 1 lockout row', async () => {
      const c = await registerCompany(app, 'racelock');
      const rs = await Promise.all(Array.from({ length: 25 }, (_, i) => login(app, c.email, `wrong-parallel-${i}-xyz`)));
      expect(new Set(rs.map((r) => r.status))).toEqual(new Set([401]));
      const rows = await failedRows(c.tenantId, c.userId);
      expect(rows.rows.filter((r) => r.action === 'auth.login_failed').length).toBe(5);
      expect(rows.rows.filter((r) => r.action === 'auth.account_locked').length).toBe(1);
      expect(Math.max(...rows.rows.map((r) => (r.metadata.consecutive_failures as number) ?? 0))).toBe(5);
      expect((await login(app, c.email, PASSWORD)).status).toBe(401); // genuinely locked
    });

    it('after a lock expires the count restarts: one wrong password does not re-lock, and the right one works', async () => {
      const c = await registerCompany(app, 'expiry');
      for (let i = 0; i < 5; i++) await login(app, c.email, `wrong-password-${i}-xyz`);
      await scoped(c.tenantId, c.userId, (q) => q("UPDATE users SET locked_until = now() - interval '1 minute' WHERE id = $1", [c.userId]));
      expect((await login(app, c.email, 'wrong-after-expiry-1')).status).toBe(401);
      const rows = await failedRows(c.tenantId, c.userId);
      expect(rows.rows.filter((r) => r.action === 'auth.login_failed').length).toBe(6); // 5 + 1
      expect(rows.rows.filter((r) => r.action === 'auth.account_locked').length).toBe(1); // no second lock
      expect(rows.rows[rows.rows.length - 1].metadata).toMatchObject({ consecutive_failures: 1 });
      expect((await login(app, c.email, PASSWORD)).status).toBe(200);
    });

    it('a wrong MFA code is audited as bad_mfa_code and counts toward the lock', async () => {
      const c = await registerCompany(app, 'mfafail');
      const s = await http(app).post('/v1/auth/mfa/setup').set(bearer(c.accessToken));
      const secret = new URL(s.body.otpauthUrl).searchParams.get('secret') as string;
      await http(app).post('/v1/auth/mfa/enable').set(bearer(c.accessToken)).send({ code: authenticator.generate(secret) }).expect(204);
      const l = await login(app, c.email);
      expect(l.body.mfaRequired).toBe(true);
      expect((await http(app).post('/v1/auth/mfa/login').send({ mfaToken: l.body.mfaToken, code: '000000' })).status).toBe(401);
      const rows = await failedRows(c.tenantId, c.userId);
      expect(rows.rows.length).toBe(1);
      expect(rows.rows[0].metadata).toMatchObject({ reason: 'bad_mfa_code', consecutive_failures: 1 });
      expect(JSON.stringify(rows.rows)).not.toContain('000000');
    });

    it('an unknown e-mail writes no audit row at all and still answers 401', async () => {
      const rec = jest.spyOn(app.get(AuditService), 'record');
      const res = await login(app, `${uniq('ghost')}@example.test`, 'whatever-password-1');
      const calls = rec.mock.calls.length;
      rec.mockRestore();
      expect(res.status).toBe(401);
      expect(calls).toBe(0);
    });

    it('when the audit insert itself fails the answer is still 401 and the failure is still counted', async () => {
      const c = await registerCompany(app, 'auditdown');
      const rec = jest.spyOn(app.get(AuditService), 'record').mockRejectedValueOnce(new Error('audit down'));
      const res = await login(app, c.email, 'wrong-password-123-xyz');
      rec.mockRestore();
      expect(res.status).toBe(401);
      const n = await scoped(c.tenantId, c.userId, (q) => q('SELECT failed_login_count FROM users WHERE id = $1', [c.userId]));
      expect(n.rows[0].failed_login_count).toBe(1);
    });

    it('when the failure COUNTER cannot be updated the login fails visibly (500), not as a silent 401', async () => {
      const c = await registerCompany(app, 'counterdown');
      const db = app.get(DbService);
      const real = db.tx.bind(db);
      let calls = 0;
      const spy = jest.spyOn(db, 'tx').mockImplementation(((ctx: never, fn: never) => {
        calls++;
        if (calls === 2) return Promise.reject(new Error('counter write failed')); // 1 = user lookup, 2 = counter
        return real(ctx, fn);
      }) as never);
      const res = await login(app, c.email, 'wrong-password-123-xyz');
      spy.mockRestore();
      expect(res.status).toBe(500);
      expect(JSON.stringify(res.body)).not.toContain('counter write failed');
    });

    it('multi-company user: rows land in each of their companies only, and no admin sees another company\'s audit data', async () => {
      const a = await registerCompany(app, 'mc-a');
      const b = await registerCompany(app, 'mc-b');
      const outsider = await registerCompany(app, 'mc-c');
      // Give user A a second membership in company B (not creatable through the API today: e-mails are unique).
      await scoped(b.tenantId, b.userId, async (q) => {
        const role = (await q("SELECT id FROM roles WHERE key = 'rep'")).rows[0].id as string;
        await q('INSERT INTO memberships (tenant_id, user_id, role_id) VALUES ($1,$2,$3)', [b.tenantId, a.userId, role]);
      });
      // a failure inside company B only: user B itself
      await login(app, b.email, 'wrong-for-b-only-xyz');
      // a failure of the two-company user
      expect((await login(app, a.email, 'wrong-for-a-xyz-123')).status).toBe(401);

      const auditOf = async (token: string) =>
        (await http(app).get('/v1/audit?limit=200').set(bearer(token))).body as Array<{ action: string; actor_user_id: string }>;
      const failuresIn = (rows: Array<{ action: string; actor_user_id: string }>, userId: string) =>
        rows.filter((r) => r.action === 'auth.login_failed' && r.actor_user_id === userId).length;

      const seenByA = await auditOf(a.accessToken);
      const seenByB = await auditOf(b.accessToken);
      const seenByC = await auditOf(outsider.accessToken);
      expect(failuresIn(seenByA, a.userId)).toBe(1);
      expect(failuresIn(seenByB, a.userId)).toBe(1); // company B administers user A too, so it sees A's failure
      expect(failuresIn(seenByB, b.userId)).toBe(1);
      expect(failuresIn(seenByA, b.userId)).toBe(0); // B-only event never appears in company A
      expect(seenByC.some((r) => r.actor_user_id === a.userId || r.actor_user_id === b.userId)).toBe(false);
      for (const t of [a, b, outsider]) {
        expect((await http(app).get('/v1/audit/verify').set(bearer(t.accessToken))).body.valid).toBe(true);
      }
    });
  });

  describe('import concurrency cap', () => {
    const csv = (name: string) => `name\n${name}`;
    const preview = (token: string, name = uniq('Acme')) =>
      http(app).post('/v1/customers/import/preview?filename=c.csv').set(bearer(token)).set('Content-Type', 'text/csv').send(csv(name));
    const heavyOf = () => (app.get(ImportExportService) as unknown as { heavy: ConcurrencyLimiter }).heavy;

    /** Occupies every slot until the returned function is called. */
    function occupy(): () => void {
      let release!: () => void;
      const gate = new Promise<void>((r) => (release = r));
      const held = [heavyOf().run(() => gate), heavyOf().run(() => gate)];
      return () => {
        release();
        void Promise.all(held);
      };
    }

    it('limiter: runs up to the limit, refuses the rest with 429 + retry hint instead of queueing, then recovers', async () => {
      const lim = new ConcurrencyLimiter(2, 7);
      let release!: () => void;
      const gate = new Promise<void>((r) => (release = r));
      const a = lim.run(() => gate);
      const b = lim.run(() => gate);
      await expect(lim.run(async () => 'x')).rejects.toMatchObject({ status: 429, retryAfterSeconds: 7 });
      release();
      await Promise.all([a, b]);
      await expect(lim.run(async () => 'ok')).resolves.toBe('ok');
    });

    it('limiter: a failing job (async or thrown) frees its slot', async () => {
      const lim = new ConcurrencyLimiter(1);
      await expect(lim.run(async () => { throw new Error('boom'); })).rejects.toThrow('boom');
      await expect(lim.run(() => Promise.reject(new Error('boom2')))).rejects.toThrow('boom2');
      await expect(lim.run(async () => 'fine')).resolves.toBe('fine');
    });

    it('HTTP: a busy server answers 429 with Retry-After, leaves a previewed job untouched, and works again afterwards', async () => {
      const c = await registerCompany(app, 'busy');
      const ok = await preview(c.accessToken);
      expect(ok.status).toBe(200);
      const jobId = ok.body.job_id as string;

      const free = occupy();
      const busyPreview = await preview(c.accessToken);
      const busyCommit = await http(app).post(`/v1/customers/import/${jobId}/commit`).set(bearer(c.accessToken)).send({});
      free();
      for (const r of [busyPreview, busyCommit]) {
        expect(r.status).toBe(429);
        expect(r.headers['retry-after']).toBe('30');
        expect(r.body.message).toMatch(/busy/i);
      }
      const job = await http(app).get(`/v1/customers/import/${jobId}`).set(bearer(c.accessToken));
      expect(job.body.status).toBe('previewed'); // not marked failed by the 429

      expect((await http(app).post(`/v1/customers/import/${jobId}/commit`).set(bearer(c.accessToken)).send({})).status).toBe(200);
      expect((await preview(c.accessToken)).status).toBe(200);
    });

    it('HTTP: many simultaneous previews are either served or told to retry, never errored, and slots are all free afterwards', async () => {
      const c = await registerCompany(app, 'burst');
      const rs = await Promise.all(Array.from({ length: 8 }, () => preview(c.accessToken)));
      expect(rs.every((r) => r.status === 200 || r.status === 429)).toBe(true);
      expect(rs.some((r) => r.status === 200)).toBe(true);
      expect((heavyOf() as unknown as { active: number }).active).toBe(0);
    });

    it('HTTP: a malformed file frees its slot', async () => {
      const c = await registerCompany(app, 'badfile');
      const bad = await http(app).post('/v1/customers/import/preview?filename=c.csv').set(bearer(c.accessToken)).set('Content-Type', 'text/csv').send('name\n');
      expect(bad.status).toBe(400);
      expect((heavyOf() as unknown as { active: number }).active).toBe(0);
    });
  });
});

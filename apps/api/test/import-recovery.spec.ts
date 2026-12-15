import { INestApplication } from '@nestjs/common';
import { Pool } from 'pg';
import { AllExceptionsFilter } from '../src/common/exception.filter';
import { DbService } from '../src/db/db.service';
import { ImportExportService } from '../src/import-export/import-export.module';
import { appPool, bearer, bootApp, Company, http, registerCompany, uniq } from './helpers';

/**
 * Verification of failure recovery in the import path: parsing failure, database error, transaction timeout and
 * an unexpected application exception. After each one: the concurrency slot is free, no pooled connection is
 * checked out or left in an open transaction, nothing was half-written, the process did not crash, and the next
 * import works. The timeout uses a 1 s limit injected into the same SET LOCAL statement the application issues
 * (the real 180 s value is asserted separately), so the real PostgreSQL mechanism runs without a 3-minute wait.
 */
describe('import failure recovery', () => {
  let app: INestApplication;
  let monitor: Pool;
  let c: Company;
  const fatal: unknown[] = [];
  const onFatal = (e: unknown) => fatal.push(e);

  type Hook = (sql: string) => string | undefined | Promise<string | undefined>;
  let spy: jest.SpyInstance | undefined;

  beforeAll(async () => {
    app = await bootApp();
    monitor = appPool();
    c = await registerCompany(app, 'recovery');
    process.on('uncaughtException', onFatal);
    process.on('unhandledRejection', onFatal);
  });
  afterAll(async () => {
    process.off('uncaughtException', onFatal);
    process.off('unhandledRejection', onFatal);
    await monitor.end();
    await app.close();
  });
  afterEach(() => {
    spy?.mockRestore();
    spy = undefined;
  });

  const heavy = () => (app.get(ImportExportService) as unknown as { heavy: { active: number } }).heavy;
  const poolOf = () => (app.get(DbService) as unknown as { pool: Pool & { totalCount: number; idleCount: number; waitingCount: number } }).pool;

  /** Runs every database call of the import service through a client whose queries pass through `hook`. */
  function instrument(hook: Hook): void {
    const db = app.get(DbService);
    const real = db.tx.bind(db);
    spy = jest.spyOn(db, 'tx').mockImplementation(((ctx: never, fn: (cl: unknown) => unknown) =>
      real(ctx, (client) =>
        fn(
          new Proxy(client, {
            get(t, p, r) {
              if (p !== 'query') return Reflect.get(t, p, r);
              return async (sql: unknown, ...rest: unknown[]) => {
                const out = typeof sql === 'string' ? await hook(sql) : undefined;
                // a replacement statement is sent without the original statement's bind parameters
                return (t.query as (...a: unknown[]) => unknown)(out ?? sql, ...(out === undefined ? rest : []));
              };
            },
          }),
        ) as never)) as never);
  }

  const preview = (name = uniq('Acme'), body: string | Buffer = `name\n${name}`, type = 'text/csv', file = 'c.csv') =>
    http(app).post(`/v1/customers/import/preview?filename=${file}`).set(bearer(c.accessToken)).set('Content-Type', type).send(body);

  /** The invariants that must hold after any failure. */
  async function expectHealthy(): Promise<void> {
    spy?.mockRestore();
    spy = undefined;
    const pp = poolOf();
    // eslint-disable-next-line no-console
    console.log(`state: slotsInUse=${heavy().active} pool total=${pp.totalCount} idle=${pp.idleCount} waiting=${pp.waitingCount}`);
    expect(heavy().active).toBe(0); // slot released
    const p = poolOf();
    expect(p.waitingCount).toBe(0);
    expect(p.totalCount - p.idleCount).toBe(0); // nothing checked out
    const open = await monitor.query(
      `SELECT count(*)::int AS n FROM pg_stat_activity
        WHERE datname = current_database() AND usename = current_user AND pid <> pg_backend_pid()
          AND state IN ('idle in transaction', 'idle in transaction (aborted)')`,
    );
    expect(open.rows[0].n).toBe(0); // no transaction left open
    expect((await http(app).get('/v1/health')).status).toBe(200);
    const next = await preview(); // a following import works
    expect(next.status).toBe(200);
    expect(fatal).toEqual([]); // the process did not see an uncaught error
  }

  const seedStaged = async (): Promise<string> => {
    // An expired preview whose staged data the next preview wipes; used to prove a failed preview rolls back.
    const client = await monitor.connect();
    try {
      await client.query('BEGIN');
      await client.query("SELECT set_config('app.tenant_id',$1,true), set_config('app.user_id',$2,true)", [c.tenantId, c.userId]);
      const r = await client.query(
        `INSERT INTO import_jobs (tenant_id, created_by, kind, file_name, staged_rows, expires_at)
         VALUES ($1,$2,'customers','rollback-probe.csv','[{"name":"Probe"}]', now() - interval '1 hour') RETURNING id`,
        [c.tenantId, c.userId],
      );
      await client.query('COMMIT');
      return r.rows[0].id as string;
    } finally {
      client.release();
    }
  };
  const probeStaged = async (id: string): Promise<boolean> => {
    const client = await monitor.connect();
    try {
      await client.query('BEGIN');
      await client.query("SELECT set_config('app.tenant_id',$1,true), set_config('app.user_id',$2,true)", [c.tenantId, c.userId]);
      const r = await client.query('SELECT staged_rows IS NOT NULL AS has FROM import_jobs WHERE id = $1', [id]);
      await client.query('ROLLBACK');
      return r.rows[0].has as boolean;
    } finally {
      client.release();
    }
  };

  it('the application really asks PostgreSQL for a 180 s transaction limit', async () => {
    const seen: string[] = [];
    instrument((sql) => {
      if (sql.startsWith('SET LOCAL transaction_timeout')) seen.push(sql);
      return undefined;
    });
    expect((await preview()).status).toBe(200);
    expect(seen).toEqual(["SET LOCAL transaction_timeout = '180s'"]);
    await expectHealthy();
  });

  it('PostgreSQL accepts the setting and applies it (short value, read back inside the transaction)', async () => {
    const client = await monitor.connect();
    try {
      await client.query('BEGIN');
      await client.query("SET LOCAL transaction_timeout = '180s'");
      expect((await client.query('SHOW transaction_timeout')).rows[0].transaction_timeout).toBe('3min');
      await client.query('ROLLBACK');
    } finally {
      client.release();
    }
  });

  describe('1. spreadsheet parsing failure', () => {
    it('a corrupt .xlsx answers 400, frees the slot, leaves nothing open, and the next import works', async () => {
      const res = await preview('x', Buffer.from('this is not a zip file at all'), 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'c.xlsx');
      expect(res.status).toBe(400);
      await expectHealthy();
    });
    it('a file with no data rows answers 400 and frees the slot', async () => {
      expect((await preview('x', 'name\n')).status).toBe(400);
      await expectHealthy();
    });
  });

  describe('2. database transaction failure', () => {
    it('a real SQL error in the middle of a preview rolls everything back, answers 500, and recovers', async () => {
      const probe = await seedStaged();
      instrument((sql) => (sql.startsWith('INSERT INTO import_jobs') ? 'SELECT 1/0' : undefined)); // real division_by_zero (22012)
      const res = await preview();
      expect(res.status).toBe(500);
      expect(JSON.stringify(res.body)).not.toMatch(/division|1\/0/i); // internals not leaked
      expect(await probeStaged(probe)).toBe(true); // the wipe of the expired job done earlier in the same transaction was rolled back
      await expectHealthy();
    });

    it('a failing commit rolls back its inserts, marks the job failed, wipes its staged data, frees the slot', async () => {
      const ok = await preview(uniq('CommitFail'));
      const jobId = ok.body.job_id as string;
      instrument((sql) => (sql.startsWith('INSERT INTO customers') ? 'SELECT 1/0' : undefined));
      const res = await http(app).post(`/v1/customers/import/${jobId}/commit`).set(bearer(c.accessToken)).send({});
      expect(res.status).toBe(500);
      spy?.mockRestore();
      spy = undefined;
      const job = await http(app).get(`/v1/customers/import/${jobId}`).set(bearer(c.accessToken));
      expect(job.body.status).toBe('failed');
      const list = await http(app).get('/v1/customers?q=CommitFail').set(bearer(c.accessToken));
      expect(list.body.items.length).toBe(0); // nothing half-imported
      await expectHealthy();
    });
  });

  describe('3. transaction timeout (real PostgreSQL mechanism, 1 s limit, a 3 s sleep inside the import transaction)', () => {
    it('terminates the transaction, answers an error, releases the slot, leaves no stuck session, and the next import works', async () => {
      const probe = await seedStaged();
      let slept = false;
      instrument(async (sql) => {
        if (sql.startsWith('SET LOCAL transaction_timeout')) return "SET LOCAL transaction_timeout = '1s'";
        if (sql.startsWith('UPDATE import_jobs SET staged_rows = NULL') && !slept) {
          slept = true;
          return 'SELECT pg_sleep(3)'; // runs inside the transaction, longer than the limit
        }
        return undefined;
      });
      const started = Date.now();
      const res = await preview();
      const took = Date.now() - started;
      // Report what the API actually answers; the assertions below pin the current behaviour.
      // eslint-disable-next-line no-console
      console.log(`transaction_timeout result: HTTP ${res.status} after ${took} ms, body ${JSON.stringify(res.body)}`);
      expect(res.status).toBe(504);
      expect(res.body.message).toBe('The operation took too long and was stopped');
      expect(took).toBeLessThan(2900); // stopped by the timeout, not by the 3 s sleep ending
      expect(JSON.stringify(res.body)).not.toMatch(/timeout|pg_sleep/i); // no internals
      expect(await probeStaged(probe)).toBe(true); // nothing from the aborted transaction persisted
      await expectHealthy();
    });

    it('several timeouts in a row do not leak slots or connections', async () => {
      for (let i = 0; i < 3; i++) {
        let slept = false;
        instrument(async (sql) => {
          if (sql.startsWith('SET LOCAL transaction_timeout')) return "SET LOCAL transaction_timeout = '1s'";
          if (sql.startsWith('UPDATE import_jobs SET staged_rows = NULL') && !slept) {
            slept = true;
            return 'SELECT pg_sleep(3)';
          }
          return undefined;
        });
        expect((await preview()).status).toBe(504);
        spy?.mockRestore();
        spy = undefined;
      }
      await expectHealthy();
    });
  });

  describe('4. unexpected application exception', () => {
    it('a thrown error inside the transaction rolls back, answers 500 without internals, frees the slot, and recovers', async () => {
      const probe = await seedStaged();
      instrument((sql) => {
        if (sql.startsWith('INSERT INTO import_jobs')) throw new TypeError('unexpected internal failure');
        return undefined;
      });
      const res = await preview();
      expect(res.status).toBe(500);
      expect(JSON.stringify(res.body)).not.toContain('unexpected internal failure');
      expect(await probeStaged(probe)).toBe(true);
      await expectHealthy();
    });

    it('an exception in the middle of a burst does not disturb the other imports', async () => {
      let n = 0;
      instrument((sql) => {
        if (sql.startsWith('INSERT INTO import_jobs') && ++n === 2) throw new Error('one bad import');
        return undefined;
      });
      const rs = await Promise.all([preview(), preview(), preview()]);
      const statuses = rs.map((r) => r.status).sort();
      expect(statuses.filter((s) => s === 500).length).toBe(1);
      expect(statuses.every((s) => s === 200 || s === 500 || s === 429)).toBe(true);
      await expectHealthy();
    });
  });
  describe('DbService.tx: connection-level failures (real PostgreSQL, real physical connections)', () => {
    interface Rec { client: any; pid: number; releases: unknown[] } // eslint-disable-line @typescript-eslint/no-explicit-any
    let recs: Rec[] = [];
    let connectSpy: jest.SpyInstance | undefined;
    const db = () => app.get(DbService);
    const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

    /** Test-side tracking only: wraps pool.connect to record each checked-out client, its backend pid and its release calls. */
    function track(): void {
      recs = [];
      const pool = poolOf() as any; // eslint-disable-line @typescript-eslint/no-explicit-any
      const real = pool.connect.bind(pool);
      connectSpy = jest.spyOn(pool, 'connect').mockImplementation((async () => {
        const client = await real();
        const rec: Rec = { client, pid: client.processID as number, releases: [] };
        const orig = client.release;
        client.release = (arg?: unknown) => {
          rec.releases.push(arg);
          return orig(arg);
        };
        recs.push(rec);
        return client;
      }) as never);
    }
    beforeEach(track);
    afterEach(async () => {
      connectSpy?.mockRestore();
      connectSpy = undefined;
      expect((await http(app).get('/v1/health')).status).toBe(200); // the API stays operational after every scenario
      expect(fatal).toEqual([]); // no unhandled 'error' event / uncaught exception in any scenario
    });

    const inPool = (client: unknown): boolean => {
      const pool = poolOf() as any; // eslint-disable-line @typescript-eslint/no-explicit-any
      return pool._clients.includes(client) || pool._idle.some((i: { client: unknown }) => i.client === client);
    };
    const backendAlive = async (pid: number): Promise<boolean> => {
      for (let i = 0; i < 20; i++) {
        const r = await monitor.query('SELECT count(*)::int AS n FROM pg_stat_activity WHERE pid = $1', [pid]);
        if (r.rows[0].n === 0) return false;
        await sleep(100);
      }
      return true;
    };
    const timeoutTx = () =>
      db().tx({}, async (c) => {
        await c.query("SET LOCAL transaction_timeout = '1s'");
        await c.query('SELECT pg_sleep(3)');
      });
    const nextQuery = async () => {
      const before = recs.length;
      const r = await db().tx({}, (c) => c.query('SELECT pg_backend_pid() AS pid'));
      expect(recs.length).toBe(before + 1);
      return { rec: recs[before], pid: r.rows[0].pid as number };
    };

    it('1. one transaction timeout: the broken client is released with true, leaves the pool, its backend is gone, and a NEW physical connection serves the next query', async () => {
      await expect(timeoutTx()).rejects.toMatchObject({ code: '25P04' });
      expect(recs).toHaveLength(1);
      const broken = recs[0];
      expect(broken.releases).toEqual([true]); // released exactly once, as broken
      expect(inPool(broken.client)).toBe(false); // not returned to the pool
      expect(await backendAlive(broken.pid)).toBe(false); // PostgreSQL really ended that session

      const next = await nextQuery();
      expect(next.rec.client).not.toBe(broken.client); // a different client object...
      expect(next.rec.pid).not.toBe(broken.pid); // ...on a different physical backend process
      expect(next.pid).toBe(next.rec.pid); // and the query really ran on that new backend
      expect(next.rec.releases).toEqual([false]);
    });

    it('2. three consecutive timeouts: every broken client is distinct, discarded, released once, and the pool is clean afterwards', async () => {
      for (let i = 0; i < 3; i++) await expect(timeoutTx()).rejects.toMatchObject({ code: '25P04' });
      expect(recs).toHaveLength(3);
      expect(new Set(recs.map((r) => r.client)).size).toBe(3);
      expect(new Set(recs.map((r) => r.pid)).size).toBe(3);
      for (const r of recs) {
        expect(r.releases).toEqual([true]);
        expect(inPool(r.client)).toBe(false);
      }
      const next = await nextQuery();
      expect(recs.slice(0, 3).map((r) => r.pid)).not.toContain(next.pid);
      const p = poolOf();
      expect(p.waitingCount).toBe(0);
      expect(p.totalCount - p.idleCount).toBe(0);
      expect(p.totalCount).toBeLessThanOrEqual(1); // only the new healthy client (broken ones are not counted)
    });

    it('3. healthy clients are not discarded: released with false, reused, and error listeners do not accumulate', async () => {
      const counts: number[] = [];
      for (let i = 0; i < 6; i++) {
        await db().tx({}, (c) => c.query('SELECT 1'));
        counts.push(recs[i].client.listenerCount('error')); // measured while the client is idle in the pool
      }
      expect(recs.every((r) => r.releases.length === 1 && r.releases[0] === false)).toBe(true);
      expect(new Set(recs.map((r) => r.pid)).size).toBe(1); // the same physical connection was reused every time
      expect(new Set(counts).size).toBe(1); // listener count is constant across 6 transactions
      expect(counts[0]).toBeLessThanOrEqual(1); // only the pool's own idle listener
    });

    it('4. a normal SQL failure still rolls back and propagates the original error, and the healthy connection is reused', async () => {
      await expect(
        db().tx({}, async (c) => {
          await c.query('CREATE TEMP TABLE recovery_probe (x int)');
          await c.query('INSERT INTO recovery_probe VALUES (1)');
          await c.query('SELECT 1/0');
        }),
      ).rejects.toMatchObject({ code: '22012' });
      expect(recs[0].releases).toEqual([false]);
      expect(inPool(recs[0].client)).toBe(true);
      const next = await db().tx({}, (c) => c.query("SELECT to_regclass('pg_temp.recovery_probe') AS t"));
      expect(next.rows[0].t).toBeNull(); // rolled back: the temp table did not survive
      expect(recs[1].pid).toBe(recs[0].pid); // same physical connection, proving it was kept
    });

    it('4b. statement_timeout (query cancelled, session alive) is a normal failure: rolled back, connection kept', async () => {
      await expect(
        db().tx({}, async (c) => {
          await c.query("SET LOCAL statement_timeout = '200ms'");
          await c.query('SELECT pg_sleep(2)');
        }),
      ).rejects.toMatchObject({ code: '57014' });
      expect(recs[0].releases).toEqual([false]);
      expect((await nextQuery()).rec.pid).toBe(recs[0].pid);
    });

    it('5. pg_terminate_backend while a query is running: rejects with 57P01, discards the client, next query uses a new connection', async () => {
      await expect(
        db().tx({}, async (c) => {
          const pid = (await c.query('SELECT pg_backend_pid() AS pid')).rows[0].pid as number;
          const running = c.query('SELECT pg_sleep(5)').then(() => undefined, (e: unknown) => e); // handled at once
          await monitor.query('SELECT pg_terminate_backend($1)', [pid]);
          const err = await running;
          if (err) throw err;
        }),
      ).rejects.toMatchObject({ code: '57P01' });
      const broken = recs[0];
      expect(broken.releases).toEqual([true]);
      expect(inPool(broken.client)).toBe(false);
      const next = await nextQuery();
      expect(next.rec.client).not.toBe(broken.client);
      expect(next.rec.pid).not.toBe(broken.pid);
    });

    it('6. the connection dies while the transaction is idle (asynchronous error EVENT, no active query): no crash, no COMMIT attempt, client discarded', async () => {
      await expect(
        db().tx({}, async (c) => {
          const pid = (await c.query('SELECT pg_backend_pid() AS pid')).rows[0].pid as number;
          await monitor.query('SELECT pg_terminate_backend($1)', [pid]);
          await sleep(600); // the error event reaches the client here, while it is checked out and idle
          return 'work finished'; // the transaction function itself "succeeds"
        }),
      ).rejects.toThrow(/terminat/i); // ...but the transaction must NOT report success
      const broken = recs[0];
      expect(broken.releases).toEqual([true]);
      expect(inPool(broken.client)).toBe(false);
      await sleep(300); // give any late event from the dead socket time to (not) blow up
      const next = await nextQuery();
      expect(next.rec.pid).not.toBe(broken.pid);
    });

    it('7. evidence for classification: each cause has its own SQLSTATE (transaction_timeout 25P04, idle-in-transaction 25P03, terminate 57P01)', async () => {
      const codes: Record<string, string | undefined> = {};
      codes.transaction = await timeoutTx().then(() => undefined, (e) => e.code);
      codes.idle = await db()
        .tx({}, async (c) => {
          await c.query("SET LOCAL idle_in_transaction_session_timeout = '400ms'");
          await sleep(1200);
          await c.query('SELECT 1');
        })
        .then(() => undefined, (e) => e.code);
      codes.terminate = await db()
        .tx({}, async (c) => {
          const pid = (await c.query('SELECT pg_backend_pid() AS pid')).rows[0].pid as number;
          await monitor.query('SELECT pg_terminate_backend($1)', [pid]);
          await sleep(500);
          await c.query('SELECT 1');
        })
        .then(() => undefined, (e) => e.code);
      // eslint-disable-next-line no-console
      console.log(`SQLSTATE evidence: ${JSON.stringify(codes)}`);
      expect(codes).toEqual({ transaction: '25P04', idle: '25P03', terminate: '57P01' });
      expect(recs.every((r) => r.releases.length === 1 && r.releases[0] === true)).toBe(true);
    });

    it('8. nothing at the server level sets transaction_timeout by default: the only setter is the import transaction itself', async () => {
      const r = await monitor.query("SELECT source, setting FROM pg_settings WHERE name = 'transaction_timeout'");
      expect(r.rows[0]).toMatchObject({ source: 'default', setting: '0' });
    });

    it('9. HTTP: a database that terminates the session mid-import answers 503 with Retry-After, never crashes, and recovers', async () => {
      instrument((sql) => (sql.startsWith('INSERT INTO import_jobs') ? 'SELECT pg_terminate_backend(pg_backend_pid())' : undefined));
      const res = await preview();
      spy?.mockRestore();
      spy = undefined;
      expect(res.status).toBe(503);
      expect(res.headers['retry-after']).toBe('5');
      expect(JSON.stringify(res.body)).not.toMatch(/terminat|57P01|postgres/i);
      await expectHealthy();
    });

    it('10. unrelated database errors are NOT turned into 503/504: a SQL error over HTTP and an idle-in-transaction 25P03 / 57014 / 22012 in the filter all stay 500 (or their own mapping)', async () => {
      instrument((sql) => (sql.startsWith('INSERT INTO import_jobs') ? 'SELECT 1/0' : undefined));
      expect((await preview()).status).toBe(500);
      spy?.mockRestore();
      spy = undefined;
      await expectHealthy();

      const answer = (code: string) => {
        const out: { status?: number; headers: Record<string, string> } = { headers: {} };
        const res = {
          status: (n: number) => ((out.status = n), { json: () => undefined }),
          setHeader: (k: string, v: string) => void (out.headers[k] = v),
        };
        const host = { switchToHttp: () => ({ getResponse: () => res }) } as never;
        new AllExceptionsFilter().catch(Object.assign(new Error('db'), { code }), host);
        return out;
      };
      expect(answer('25P03').status).toBe(500); // a handler left a transaction idle: a bug, not an outage
      expect(answer('57014').status).toBe(500); // statement_timeout
      expect(answer('22012').status).toBe(500);
      expect(answer('25P04')).toEqual({ status: 504, headers: {} }); // no Retry-After on a request-scoped timeout
      expect(answer('57P01')).toEqual({ status: 503, headers: { 'Retry-After': '5' } });
      expect(answer('23505').status).toBe(409); // existing mappings untouched
    });
  });
});

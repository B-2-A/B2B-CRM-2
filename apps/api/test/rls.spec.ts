import { INestApplication } from '@nestjs/common';
import { Pool, PoolClient } from 'pg';
import { appPool, bearer, bootApp, Company, http, registerCompany } from './helpers';

/** Direct-SQL tests as the application role: proves isolation holds even if application code is wrong. */
describe('PostgreSQL row-level security (as crm_app)', () => {
  let app: INestApplication;
  let pool: Pool;
  let A: Company;
  let B: Company;
  let aCustomerId: string;
  let bMembershipId: string;
  let aContactId: string;
  let aActivityId: string;
  let aTaskId: string;
  let aMembershipId: string;

  async function asTenant<T>(tenantId: string | undefined, userId: string | undefined, fn: (c: PoolClient) => Promise<T>): Promise<T> {
    const c = await pool.connect();
    try {
      await c.query('BEGIN');
      await c.query("SELECT set_config('app.tenant_id', $1, true), set_config('app.user_id', $2, true)", [tenantId ?? '', userId ?? '']);
      const r = await fn(c);
      await c.query('ROLLBACK'); // never persist from these probes
      return r;
    } catch (e) {
      await c.query('ROLLBACK').catch(() => undefined);
      throw e;
    } finally {
      c.release();
    }
  }

  beforeAll(async () => {
    app = await bootApp();
    pool = appPool();
    A = await registerCompany(app, 'rlsA');
    B = await registerCompany(app, 'rlsB');
    const c = await http(app).post('/v1/customers').set(bearer(A.accessToken)).send({ name: 'Secret A Customer' });
    aCustomerId = c.body.id;
    const members = await http(app).get('/v1/members').set(bearer(B.accessToken));
    bMembershipId = members.body[0].id;
    const aMembers = await http(app).get('/v1/members').set(bearer(A.accessToken));
    aMembershipId = aMembers.body[0].id;

    const ct = await http(app).post(`/v1/customers/${aCustomerId}/contacts`).set(bearer(A.accessToken)).send({ full_name: 'Secret A Contact' });
    const act = await http(app).post(`/v1/customers/${aCustomerId}/activities`).set(bearer(A.accessToken)).send({ type: 'note', summary: 'Secret A note' });
    const task = await http(app).post('/v1/tasks').set(bearer(A.accessToken)).send({ title: 'Secret A task', customer_id: aCustomerId });
    const idem = await http(app).post('/v1/customers').set(bearer(A.accessToken)).set('Idempotency-Key', 'rls-probe-key-1').send({ name: 'Idem A customer' });
    expect([ct.status, act.status, task.status, idem.status]).toEqual([201, 201, 201, 201]);
    aContactId = ct.body.id;
    aActivityId = act.body.id;
    aTaskId = task.body.id;
  });

  afterAll(async () => {
    await pool.end();
    await app.close();
  });

  it('application role is not superuser, does not bypass RLS, and owns nothing', async () => {
    const r = await pool.query(
      `SELECT rolsuper, rolbypassrls, (SELECT count(*) FROM pg_tables WHERE tableowner = current_user AND schemaname = 'public')::int AS owned
         FROM pg_roles WHERE rolname = current_user`,
    );
    expect(r.rows[0]).toEqual({ rolsuper: false, rolbypassrls: false, owned: 0 });
  });

  it('with no tenant context, tenant tables return zero rows', async () => {
    const rows = await asTenant(undefined, undefined, async (c) => (await c.query('SELECT id FROM customers')).rows);
    expect(rows).toHaveLength(0);
  });

  it("tenant A sees its own customer; tenant B cannot see it", async () => {
    const a = await asTenant(A.tenantId, A.userId, async (c) => (await c.query('SELECT id FROM customers WHERE id = $1', [aCustomerId])).rows);
    const b = await asTenant(B.tenantId, B.userId, async (c) => (await c.query('SELECT id FROM customers WHERE id = $1', [aCustomerId])).rows);
    expect(a).toHaveLength(1);
    expect(b).toHaveLength(0);
  });

  it('tenant B cannot update or delete tenant A rows (0 rows affected / denied)', async () => {
    const upd = await asTenant(B.tenantId, B.userId, async (c) => (await c.query("UPDATE customers SET name = 'hacked' WHERE id = $1", [aCustomerId])).rowCount);
    expect(upd).toBe(0);
    await expect(
      asTenant(B.tenantId, B.userId, async (c) => c.query('DELETE FROM customers WHERE id = $1', [aCustomerId])),
    ).rejects.toThrow(); // no DELETE privilege at all
  });

  it('tenant B cannot insert a row claiming tenant A', async () => {
    await expect(
      asTenant(B.tenantId, B.userId, async (c) => c.query('INSERT INTO customers (tenant_id, name, created_by) VALUES ($1, $2, $3)', [A.tenantId, 'forged', B.userId])),
    ).rejects.toThrow();
  });

  it("a customer cannot be owned by another tenant's membership (composite foreign key)", async () => {
    await expect(
      asTenant(A.tenantId, A.userId, async (c) =>
        c.query('INSERT INTO customers (tenant_id, name, owner_membership_id, created_by) VALUES ($1, $2, $3, $4)', [A.tenantId, 'x', bMembershipId, A.userId]),
      ),
    ).rejects.toThrow();
  });

  it('tenant A cannot read tenant B memberships, roles, refresh tokens or audit rows', async () => {
    for (const table of ['memberships', 'roles', 'refresh_tokens', 'audit_log']) {
      const rows = await asTenant(A.tenantId, A.userId, async (c) =>
        (await c.query(`SELECT 1 FROM ${table} WHERE tenant_id = $1`, [B.tenantId])).rows,
      );
      expect(rows).toHaveLength(0);
    }
  });

  describe('CRM child tables (contacts, activities, tasks, tags, idempotency keys)', () => {
    const rowsOf = () => [
      ['contacts', () => aContactId],
      ['activities', () => aActivityId],
      ['tasks', () => aTaskId],
    ] as const;

    it('no tenant context returns zero rows; the owning tenant sees its row; another tenant does not', async () => {
      for (const [table, id] of rowsOf()) {
        const none = await asTenant(undefined, undefined, async (c) => (await c.query(`SELECT id FROM ${table}`)).rows);
        const a = await asTenant(A.tenantId, A.userId, async (c) => (await c.query(`SELECT id FROM ${table} WHERE id = $1`, [id()])).rows);
        const b = await asTenant(B.tenantId, B.userId, async (c) => (await c.query(`SELECT id FROM ${table} WHERE id = $1`, [id()])).rows);
        expect([table, none.length, a.length, b.length]).toEqual([table, 0, 1, 0]);
      }
    });

    it('another tenant cannot update rows (0 affected) and nobody can hard-delete', async () => {
      const sets: Record<string, string> = { contacts: "full_name = 'hacked'", activities: "summary = 'hacked'", tasks: "title = 'hacked'" };
      for (const [table, id] of rowsOf()) {
        const n = await asTenant(B.tenantId, B.userId, async (c) => (await c.query(`UPDATE ${table} SET ${sets[table]} WHERE id = $1`, [id()])).rowCount);
        expect([table, n]).toEqual([table, 0]);
        await expect(asTenant(A.tenantId, A.userId, async (c) => c.query(`DELETE FROM ${table} WHERE id = $1`, [id()]))).rejects.toThrow();
      }
    });

    it("another tenant cannot attach rows to this tenant's customer (RLS check and composite foreign key)", async () => {
      // Each statement is built for a given tenant_id value; every $n is used exactly once (an unused
      // parameter would make PostgreSQL reject the statement for the wrong reason).
      const stmts: Array<(tenantId: string) => [string, unknown[]]> = [
        (t) => ['INSERT INTO contacts (tenant_id, customer_id, full_name, created_by) VALUES ($1, $2, $3, $4)', [t, aCustomerId, 'x', B.userId]],
        (t) => [
          "INSERT INTO activities (tenant_id, customer_id, type, summary, owner_membership_id, created_by) VALUES ($1, $2, 'note', 'x', $3, $4)",
          [t, aCustomerId, bMembershipId, B.userId],
        ],
        (t) => ['INSERT INTO tasks (tenant_id, customer_id, assigned_membership_id, title, created_by) VALUES ($1, $2, $3, $4, $5)', [t, aCustomerId, bMembershipId, 'x', B.userId]],
        (t) => ['INSERT INTO customer_tags (tenant_id, customer_id, tag) VALUES ($1, $2, $3)', [t, aCustomerId, 'x']],
      ];
      for (const build of stmts) {
        // Claiming tenant A while acting as B: blocked by the row-level-security policy.
        const [sqlA, paramsA] = build(A.tenantId);
        await expect(asTenant(B.tenantId, B.userId, async (c) => c.query(sqlA, paramsA))).rejects.toThrow(/row-level security|violates/i);
        // Honest tenant B pointing at A's customer: blocked by the composite foreign key.
        const [sqlB, paramsB] = build(B.tenantId);
        await expect(asTenant(B.tenantId, B.userId, async (c) => c.query(sqlB, paramsB))).rejects.toThrow(/foreign key/i);
      }
    });

    it("a task cannot be assigned to, and an activity cannot be owned by, another tenant's membership", async () => {
      await expect(
        asTenant(A.tenantId, A.userId, async (c) =>
          c.query('INSERT INTO tasks (tenant_id, assigned_membership_id, title, created_by) VALUES ($1, $2, $3, $4)', [A.tenantId, bMembershipId, 'x', A.userId]),
        ),
      ).rejects.toThrow();
      await expect(
        asTenant(A.tenantId, A.userId, async (c) =>
          c.query("INSERT INTO activities (tenant_id, customer_id, type, summary, owner_membership_id, created_by) VALUES ($1, $2, 'note', 'x', $3, $4)", [A.tenantId, aCustomerId, bMembershipId, A.userId]),
        ),
      ).rejects.toThrow();
      // Sanity: the same statements with A's own membership are accepted.
      const ok = await asTenant(A.tenantId, A.userId, async (c) =>
        (await c.query('INSERT INTO tasks (tenant_id, assigned_membership_id, title, created_by) VALUES ($1, $2, $3, $4)', [A.tenantId, aMembershipId, 'x', A.userId])).rowCount,
      );
      expect(ok).toBe(1);
    });

    it('idempotency keys of one tenant are invisible to another', async () => {
      const a = await asTenant(A.tenantId, A.userId, async (c) => (await c.query("SELECT 1 FROM idempotency_keys WHERE key = 'rls-probe-key-1'")).rows);
      const b = await asTenant(B.tenantId, B.userId, async (c) => (await c.query("SELECT 1 FROM idempotency_keys WHERE key = 'rls-probe-key-1'")).rows);
      expect([a.length, b.length]).toEqual([1, 0]);
    });
  });

  it('the audit log cannot be updated, deleted or truncated', async () => {
    await expect(asTenant(A.tenantId, A.userId, async (c) => c.query("UPDATE audit_log SET action = 'tampered'"))).rejects.toThrow();
    await expect(asTenant(A.tenantId, A.userId, async (c) => c.query('DELETE FROM audit_log'))).rejects.toThrow();
    await expect(asTenant(A.tenantId, A.userId, async (c) => c.query('TRUNCATE audit_log'))).rejects.toThrow();
  });

  it('the audit hash chain verifies for a tenant', async () => {
    const r = await http(app).get('/v1/audit/verify').set(bearer(A.accessToken));
    expect(r.status).toBe(200);
    expect(r.body.valid).toBe(true);
  });

  it('LINT: every table with a tenant_id column has RLS enabled, forced, and at least one policy', async () => {
    const r = await pool.query(
      `SELECT c.relname, c.relrowsecurity AS enabled, c.relforcerowsecurity AS forced,
              (SELECT count(*) FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = c.relname)::int AS policies
         FROM pg_class c
         JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
        WHERE c.relkind = 'r'
          AND EXISTS (SELECT 1 FROM information_schema.columns col
                       WHERE col.table_schema = 'public' AND col.table_name = c.relname AND col.column_name = 'tenant_id')`,
    );
    expect(r.rows.length).toBeGreaterThan(0);
    const bad = r.rows.filter((x) => !x.enabled || !x.forced || x.policies < 1).map((x) => x.relname);
    expect(bad).toEqual([]);
  });
});

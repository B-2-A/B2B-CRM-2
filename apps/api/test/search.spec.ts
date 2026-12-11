import { INestApplication } from '@nestjs/common';
import { Pool } from 'pg';
import { addMember, appPool, bearer, bootApp, Company, http, registerCompany, uniq } from './helpers';

type Member = Awaited<ReturnType<typeof addMember>>;

describe('Search', () => {
  let app: INestApplication;
  let pool: Pool;
  let A: Company;
  let B: Company;
  let manager: Member;
  let rep1: Member;
  let rep2: Member;
  const tag = uniq('s').replace('-', '');

  const create = async (token: string, body: object) => {
    const r = await http(app).post('/v1/customers?force=true').set(bearer(token)).send(body);
    expect(r.status).toBe(201);
    return r.body as { id: string };
  };
  const search = (q: string, token: string) => http(app).get(`/v1/search?q=${encodeURIComponent(q)}`).set(bearer(token));

  beforeAll(async () => {
    app = await bootApp();
    pool = appPool();
    A = await registerCompany(app, 'srchA');
    B = await registerCompany(app, 'srchB');
    manager = await addMember(app, A.accessToken, 'manager', 'smgr');
    rep1 = await addMember(app, A.accessToken, 'rep', 'srep1');
    rep2 = await addMember(app, A.accessToken, 'rep', 'srep2');
  });
  afterAll(async () => {
    await pool.end();
    await app.close();
  });

  it('finds by name (Latin and Arabic), ranks exact phone first, and matches e-mail exactly', async () => {
    const byPhone = await create(rep1.accessToken, { name: `Zeta Holdings ${tag}`, phone: '+971 4 555 0100' });
    await create(rep1.accessToken, { name: `Al Noor ${tag} Trading`, email: `buyer-${tag}@alnoor.test` });
    const arabic = await create(rep1.accessToken, { name: `مؤسسة النور ${tag}`, city: 'دبي' });

    const phone = await search('0097145550100', rep1.accessToken);
    expect(phone.status).toBe(200);
    expect(phone.body.customers[0]).toMatchObject({ id: byPhone.id, score: 1 });

    const name = await search(`noor ${tag}`, rep1.accessToken);
    expect(name.body.customers.map((x: { name: string }) => x.name)).toEqual(expect.arrayContaining([`Al Noor ${tag} Trading`]));

    const email = await search(`buyer-${tag}@alnoor.test`, rep1.accessToken);
    expect(email.body.customers[0].name).toBe(`Al Noor ${tag} Trading`);
    expect(email.body.customers[0].score).toBe(1);

    const ar = await search(`النور ${tag}`, rep1.accessToken);
    expect(ar.body.customers.map((x: { id: string }) => x.id)).toContain(arabic.id);
  });

  it('is typo tolerant (trigram similarity)', async () => {
    const c = await create(rep1.accessToken, { name: `Emirates Hardware ${tag}` });
    const r = await search(`emirate hardwar ${tag}`, rep1.accessToken);
    expect(r.body.customers.map((x: { id: string }) => x.id)).toContain(c.id);
  });

  it('also searches contacts, following the visibility of their customer', async () => {
    const c = await create(rep1.accessToken, { name: `Contact Holder ${tag}` });
    const ct = await http(app).post(`/v1/customers/${c.id}/contacts`).set(bearer(rep1.accessToken)).send({ full_name: `Khalid Mansour ${tag}`, phone: '+971 50 777 8899' });
    expect(ct.status).toBe(201);

    const own = await search(`khalid mansour ${tag}`, rep1.accessToken);
    expect(own.body.contacts.map((x: { id: string }) => x.id)).toContain(ct.body.id);
    const byPhone = await search('971507778899', rep1.accessToken);
    expect(byPhone.body.contacts[0].id).toBe(ct.body.id);

    const other = await search(`khalid mansour ${tag}`, rep2.accessToken);
    expect(other.body.contacts).toHaveLength(0);
    const mgr = await search(`khalid mansour ${tag}`, manager.accessToken);
    expect(mgr.body.contacts.map((x: { id: string }) => x.id)).toContain(ct.body.id);
  });

  it('reps only find their own customers; managers find all; archived customers are hidden', async () => {
    const mine = await create(rep1.accessToken, { name: `Scoped ${tag} Mine` });
    const theirs = await create(rep2.accessToken, { name: `Scoped ${tag} Theirs` });
    const gone = await create(rep2.accessToken, { name: `Scoped ${tag} Archived` });
    expect((await http(app).post(`/v1/customers/${gone.id}/archive`).set(bearer(manager.accessToken))).status).toBe(200);

    const ids = (r: { body: { customers: Array<{ id: string }> } }) => r.body.customers.map((x) => x.id);
    const repResult = ids(await search(`scoped ${tag}`, rep1.accessToken));
    expect(repResult).toContain(mine.id);
    expect(repResult).not.toContain(theirs.id);
    const mgrResult = ids(await search(`scoped ${tag}`, manager.accessToken));
    expect(mgrResult).toEqual(expect.arrayContaining([mine.id, theirs.id]));
    expect(mgrResult).not.toContain(gone.id);
  });

  it('never returns another company data, even for an exact phone or e-mail match', async () => {
    // A distinct token: company A's own fixtures share `tag`, so fuzzy name matching against them is legitimate.
    const bTag = uniq('qzx').replace('-', '');
    const bCust = await create(B.accessToken, { name: `Vexillum ${bTag} Holdings`, phone: '+971 2 333 4455', email: `secret-${bTag}@b.test` });
    for (const q of [`vexillum ${bTag} holdings`, '97123334455', `secret-${bTag}@b.test`]) {
      const r = await search(q, A.accessToken);
      expect(r.status).toBe(200);
      expect(r.body.customers.map((x: { id: string }) => x.id)).not.toContain(bCust.id);
      expect(r.body.customers).toHaveLength(0);
      expect(r.body.contacts).toHaveLength(0);
    }
    // Control: the owning company does find it.
    expect((await search(`vexillum ${bTag} holdings`, B.accessToken)).body.customers.map((x: { id: string }) => x.id)).toContain(bCust.id);
  });

  it('validates the query and requires authentication', async () => {
    expect((await search('a', rep1.accessToken)).status).toBe(400); // too short
    expect((await search('x'.repeat(101), rep1.accessToken)).status).toBe(400);
    expect((await http(app).get('/v1/search')).status).toBe(401);
    expect((await http(app).get('/v1/search').set(bearer(rep1.accessToken))).status).toBe(400); // missing q
    // Wildcard characters are data, not patterns.
    const r = await search('%%', rep1.accessToken);
    expect(r.status).toBe(200);
    expect(r.body.customers).toHaveLength(0);
  });

  it('the main query shapes can use indexes (planner check with sequential scans disabled)', async () => {
    const explain = async (sql: string, params: unknown[], extra = '') => {
      const c = await pool.connect();
      try {
        await c.query('BEGIN');
        await c.query("SELECT set_config('app.tenant_id', $1, true), set_config('app.user_id', $2, true)", [A.tenantId, A.userId]);
        await c.query('SET LOCAL enable_seqscan = off');
        if (extra) await c.query(extra);
        const r = await c.query(`EXPLAIN ${sql}`, params);
        return r.rows.map((x) => x['QUERY PLAN']).join('\n');
      } finally {
        await c.query('ROLLBACK');
        c.release();
      }
    };
    // Trigram indexes: on a near-empty test table the planner (estimating 1 row) always prefers the tenant-leading
    // btree, so a plan assertion would be meaningless here. We assert the GIN trigram indexes exist with the right
    // operator class; whether they win at realistic volume is NOT verified yet (load test, Phase 8).
    const trgm = await pool.query(
      `SELECT indexname, indexdef FROM pg_indexes WHERE schemaname = 'public' AND indexname IN ('customers_name_trgm', 'contacts_name_trgm')`,
    );
    expect(trgm.rows).toHaveLength(2);
    for (const row of trgm.rows) expect(row.indexdef).toMatch(/USING gin \(normalized_name gin_trgm_ops\)/);

    const phone = await explain('SELECT id FROM customers WHERE normalized_phone = $1', ['971501112222']);
    expect(phone).toMatch(/customers_phone_idx/);

    const list = await explain("SELECT id FROM customers WHERE status = 'active' AND archived_at IS NULL ORDER BY created_at DESC, id DESC LIMIT 50", []);
    expect(list).toMatch(/customers_status_idx|customers_tenant_idx/);
    expect(list).not.toMatch(/Seq Scan on customers/);

    const owner = await explain('SELECT id FROM customers WHERE owner_membership_id = $1 ORDER BY created_at DESC, id DESC LIMIT 50', [A.userId]);
    expect(owner).toMatch(/customers_owner_idx/);
  });
});

import { INestApplication } from '@nestjs/common';
import { randomUUID } from 'node:crypto';
import { addMember, bearer, bootApp, Company, http, registerCompany } from './helpers';

describe('Company A / Company B isolation and RBAC (through the HTTP API)', () => {
  let app: INestApplication;
  let A: Company;
  let B: Company;
  let aCustomerId: string;

  beforeAll(async () => {
    app = await bootApp();
    A = await registerCompany(app, 'isoA');
    B = await registerCompany(app, 'isoB');
    const c = await http(app).post('/v1/customers').set(bearer(A.accessToken)).send({ name: 'A only' });
    expect(c.status).toBe(201);
    aCustomerId = c.body.id;
  });
  afterAll(async () => app.close());

  it('B cannot read A customer by id (404, same as nonexistent)', async () => {
    const r = await http(app).get(`/v1/customers/${aCustomerId}`).set(bearer(B.accessToken));
    const none = await http(app).get(`/v1/customers/${randomUUID()}`).set(bearer(B.accessToken));
    expect(r.status).toBe(404);
    expect(none.status).toBe(404);
    expect(r.body.message).toBe(none.body.message);
  });

  it('B list does not contain A data', async () => {
    const r = await http(app).get('/v1/customers').set(bearer(B.accessToken));
    expect(r.status).toBe(200);
    expect(r.body.items.find((x: { id: string }) => x.id === aCustomerId)).toBeUndefined();
  });

  it('B cannot archive A customer', async () => {
    const r = await http(app).post(`/v1/customers/${aCustomerId}/archive`).set(bearer(B.accessToken));
    expect(r.status).toBe(404);
    const still = await http(app).get(`/v1/customers/${aCustomerId}`).set(bearer(A.accessToken));
    expect(still.body.archived_at).toBeNull();
  });

  it('forged tenant headers are ignored', async () => {
    const r = await http(app).get(`/v1/customers/${aCustomerId}`).set(bearer(B.accessToken)).set('X-Tenant-Id', A.tenantId);
    expect(r.status).toBe(404);
  });

  it('tenant fields in a request body are rejected (whitelist validation)', async () => {
    const r = await http(app).post('/v1/customers').set(bearer(B.accessToken)).send({ name: 'x', tenant_id: A.tenantId, tenantId: A.tenantId });
    expect(r.status).toBe(400);
  });

  it('B members and audit lists never include A', async () => {
    const m = await http(app).get('/v1/members').set(bearer(B.accessToken));
    expect(JSON.stringify(m.body)).not.toContain(A.email);
    const a = await http(app).get('/v1/audit').set(bearer(B.accessToken));
    expect(a.status).toBe(200);
    expect(JSON.stringify(a.body)).not.toContain(aCustomerId);
  });

  it('B admin cannot disable or revoke sessions of an A membership', async () => {
    const aMembers = await http(app).get('/v1/members').set(bearer(A.accessToken));
    const aId = aMembers.body[0].id;
    expect((await http(app).post(`/v1/members/${aId}/disable`).set(bearer(B.accessToken))).status).toBe(404);
    expect((await http(app).post(`/v1/members/${aId}/revoke-sessions`).set(bearer(B.accessToken))).status).toBe(404);
  });

  it('a tampered or foreign-signed JWT is rejected', async () => {
    const [h, p, s] = A.accessToken.split('.');
    const forgedPayload = Buffer.from(JSON.stringify({ ...JSON.parse(Buffer.from(p, 'base64url').toString()), tid: B.tenantId })).toString('base64url');
    const r = await http(app).get('/v1/customers').set(bearer(`${h}.${forgedPayload}.${s}`));
    expect(r.status).toBe(401);
    const noSig = await http(app).get('/v1/customers').set(bearer(`${h}.${p}.`));
    expect(noSig.status).toBe(401);
    expect((await http(app).get('/v1/customers')).status).toBe(401);
  });

  describe('RBAC', () => {
    let rep: Awaited<ReturnType<typeof addMember>>;
    let manager: Awaited<ReturnType<typeof addMember>>;

    beforeAll(async () => {
      rep = await addMember(app, A.accessToken, 'rep', 'rep');
      manager = await addMember(app, A.accessToken, 'manager', 'mgr');
    });

    it('rep can create but sees only their own customers', async () => {
      const mine = await http(app).post('/v1/customers').set(bearer(rep.accessToken)).send({ name: 'Rep customer' });
      expect(mine.status).toBe(201);
      const list = await http(app).get('/v1/customers').set(bearer(rep.accessToken));
      expect(list.body.items.map((x: { id: string }) => x.id)).toEqual([mine.body.id]);
      expect((await http(app).get(`/v1/customers/${aCustomerId}`).set(bearer(rep.accessToken))).status).toBe(404);
    });

    it('manager sees all company customers', async () => {
      const list = await http(app).get('/v1/customers').set(bearer(manager.accessToken));
      expect(list.body.items.some((x: { id: string }) => x.id === aCustomerId)).toBe(true);
    });

    it('rep cannot manage members, read audit, or archive', async () => {
      expect((await http(app).get('/v1/members').set(bearer(rep.accessToken))).status).toBe(403);
      expect((await http(app).post('/v1/members').set(bearer(rep.accessToken)).send({ email: 'z@example.test', password: 'Correct-Horse-Battery-9', roleKey: 'rep' })).status).toBe(403);
      expect((await http(app).get('/v1/audit').set(bearer(rep.accessToken))).status).toBe(403);
      expect((await http(app).post(`/v1/customers/${aCustomerId}/archive`).set(bearer(rep.accessToken))).status).toBe(403);
    });

    it('manager cannot create an admin (no privilege escalation)', async () => {
      const r = await http(app).post('/v1/members').set(bearer(manager.accessToken)).send({ email: 'esc@example.test', password: 'Correct-Horse-Battery-9', roleKey: 'admin' });
      expect([403]).toContain(r.status);
    });

    it('disabling a member blocks their existing access token immediately', async () => {
      const victim = await addMember(app, A.accessToken, 'rep', 'victim');
      expect((await http(app).get('/v1/customers').set(bearer(victim.accessToken))).status).toBe(200);
      expect((await http(app).post(`/v1/members/${victim.membershipId}/disable`).set(bearer(A.accessToken))).status).toBe(200);
      expect((await http(app).get('/v1/customers').set(bearer(victim.accessToken))).status).toBe(401);
    });

    it('logout revokes the session for the access token', async () => {
      const u = await addMember(app, A.accessToken, 'rep', 'lo');
      expect((await http(app).post('/v1/auth/logout').set(bearer(u.accessToken))).status).toBe(204);
      expect((await http(app).get('/v1/customers').set(bearer(u.accessToken))).status).toBe(401);
      expect((await http(app).post('/v1/auth/refresh').send({ refreshToken: u.refreshToken })).status).toBe(401);
    });
  });
});

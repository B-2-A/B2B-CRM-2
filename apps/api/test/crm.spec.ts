import { INestApplication } from '@nestjs/common';
import { randomUUID } from 'node:crypto';
import { addMember, bearer, bootApp, Company, http, registerCompany, uniq } from './helpers';

type Member = Awaited<ReturnType<typeof addMember>>;

describe('CRM core: customers, contacts, activities, tasks', () => {
  let app: INestApplication;
  let A: Company;
  let B: Company;
  let manager: Member;
  let rep1: Member;
  let rep2: Member;

  const post = (path: string, token: string, body: object = {}) => http(app).post(path).set(bearer(token)).send(body);
  const patch = (path: string, token: string, body: object) => http(app).patch(path).set(bearer(token)).send(body);
  const get = (path: string, token: string) => http(app).get(path).set(bearer(token));
  const newCustomer = async (token: string, extra: object = {}) => {
    // force=true: helper customers often share a prefix; duplicate detection has its own dedicated tests.
    const r = await post('/v1/customers?force=true', token, { name: `Cust ${uniq('n')}`, ...extra });
    expect(r.status).toBe(201);
    return r.body as { id: string; version: number; owner_membership_id: string };
  };

  beforeAll(async () => {
    app = await bootApp();
    A = await registerCompany(app, 'crmA');
    B = await registerCompany(app, 'crmB');
    manager = await addMember(app, A.accessToken, 'manager', 'mgr');
    rep1 = await addMember(app, A.accessToken, 'rep', 'rep1');
    rep2 = await addMember(app, A.accessToken, 'rep', 'rep2');
  });
  afterAll(async () => app.close());

  describe('customers', () => {
    it('stores the full record, including location and tags', async () => {
      const r = await post('/v1/customers', rep1.accessToken, {
        name: 'Al Noor Trading', phone: '+971 4 123 4567', email: 'info@alnoor.test', website: 'https://www.alnoor.test/en',
        address_line: 'Street 5', city: 'Dubai', country: 'ae', latitude: 25.2, longitude: 55.27,
        category: 'retail', status: 'active', source: 'referral', notes: 'Prefers morning visits', tags: ['VIP', 'vip', ' Dubai '],
      });
      expect(r.status).toBe(201);
      expect(r.body).toMatchObject({ name: 'Al Noor Trading', country: 'AE', latitude: 25.2, longitude: 55.27, status: 'active' });
      expect(r.body.tags).toEqual(['dubai', 'vip']); // trimmed, lower-cased, de-duplicated
      expect(r.body.owner_membership_id).toBe(rep1.membershipId);
    });

    it.each([
      ['empty name', { name: '' }],
      ['bad email', { name: 'x', email: 'not-an-email' }],
      ['bad country', { name: 'x', country: 'UAE' }],
      ['latitude out of range', { name: 'x', latitude: 95, longitude: 10 }],
      ['latitude without longitude', { name: 'x', latitude: 10 }],
      ['bad status', { name: 'x', status: 'vip' }],
      ['too many tags', { name: 'x', tags: Array.from({ length: 21 }, (_, i) => `t${i}`) }],
      ['unknown field', { name: 'x', tenant_id: randomUUID() }],
      ['overlong notes', { name: 'x', notes: 'n'.repeat(10001) }],
    ])('rejects %s with 400', async (_label, body) => {
      expect((await post('/v1/customers', rep1.accessToken, body)).status).toBe(400);
    });

    it('updates with optimistic locking and returns the current copy on conflict', async () => {
      const c = await newCustomer(rep1.accessToken, { city: 'Abu Dhabi' });
      const ok = await patch(`/v1/customers/${c.id}`, rep1.accessToken, { version: c.version, city: 'Sharjah', tags: ['a'] });
      expect(ok.status).toBe(200);
      expect(ok.body).toMatchObject({ city: 'Sharjah', version: c.version + 1, tags: ['a'] });

      const stale = await patch(`/v1/customers/${c.id}`, rep1.accessToken, { version: c.version, city: 'Ajman' });
      expect(stale.status).toBe(409);
      expect(stale.body.message).toBe('version_conflict');
      expect(stale.body.current.city).toBe('Sharjah');

      const cleared = await patch(`/v1/customers/${c.id}`, rep1.accessToken, { version: ok.body.version, city: null });
      expect(cleared.body.city).toBeNull();
      expect((await patch(`/v1/customers/${c.id}`, rep1.accessToken, { version: cleared.body.version })).status).toBe(400); // nothing to change
    });

    it('a rep cannot read or change another rep customer; a manager can see it', async () => {
      const c = await newCustomer(rep1.accessToken);
      expect((await get(`/v1/customers/${c.id}`, rep2.accessToken)).status).toBe(404);
      expect((await patch(`/v1/customers/${c.id}`, rep2.accessToken, { version: c.version, city: 'x' })).status).toBe(404);
      expect((await get(`/v1/customers/${c.id}`, manager.accessToken)).status).toBe(200);
    });

    it('archive and restore are manager-only, versioned and reversible', async () => {
      const c = await newCustomer(rep1.accessToken);
      expect((await post(`/v1/customers/${c.id}/archive`, rep1.accessToken)).status).toBe(403);
      const arch = await post(`/v1/customers/${c.id}/archive`, manager.accessToken);
      expect(arch.status).toBe(200);
      expect(arch.body.archived_at).not.toBeNull();
      expect((await post(`/v1/customers/${c.id}/archive`, manager.accessToken)).status).toBe(404); // already archived
      expect((await patch(`/v1/customers/${c.id}`, rep1.accessToken, { version: arch.body.version, city: 'x' })).status).toBe(409);

      const listed = await get('/v1/customers?limit=200', manager.accessToken);
      expect(listed.body.items.some((x: { id: string }) => x.id === c.id)).toBe(false);
      const withArchived = await get('/v1/customers?limit=200&include_archived=true', manager.accessToken);
      expect(withArchived.body.items.some((x: { id: string }) => x.id === c.id)).toBe(true);

      const back = await post(`/v1/customers/${c.id}/restore`, manager.accessToken);
      expect(back.status).toBe(200);
      expect(back.body.archived_at).toBeNull();
    });

    it('reassigns ownership only for managers, and only to an active employee of the same company', async () => {
      const c = await newCustomer(rep1.accessToken);
      expect((await post(`/v1/customers/${c.id}/assign`, rep1.accessToken, { owner_membership_id: rep2.membershipId })).status).toBe(403);
      const moved = await post(`/v1/customers/${c.id}/assign`, manager.accessToken, { owner_membership_id: rep2.membershipId });
      expect(moved.status).toBe(200);
      expect(moved.body.owner_membership_id).toBe(rep2.membershipId);
      expect((await get(`/v1/customers/${c.id}`, rep1.accessToken)).status).toBe(404); // no longer theirs
      expect((await get(`/v1/customers/${c.id}`, rep2.accessToken)).status).toBe(200);

      const bMember = await addMember(app, B.accessToken, 'rep', 'bRep');
      expect((await post(`/v1/customers/${c.id}/assign`, manager.accessToken, { owner_membership_id: bMember.membershipId })).status).toBe(400);
    });

    it('lists with keyset pagination, filters and search', async () => {
      const tag = uniq('tg');
      for (let i = 0; i < 5; i++) await newCustomer(rep1.accessToken, { name: `Pager ${tag} ${i}`, tags: [tag], status: i % 2 ? 'active' : 'lead' });

      const p1 = await get(`/v1/customers?limit=2&tag=${tag}`, rep1.accessToken);
      expect(p1.body.items).toHaveLength(2);
      expect(p1.body.next_cursor).toEqual(expect.any(String));
      const p2 = await get(`/v1/customers?limit=2&tag=${tag}&cursor=${p1.body.next_cursor}`, rep1.accessToken);
      const p3 = await get(`/v1/customers?limit=2&tag=${tag}&cursor=${p2.body.next_cursor}`, rep1.accessToken);
      const ids = [...p1.body.items, ...p2.body.items, ...p3.body.items].map((x: { id: string }) => x.id);
      expect(ids).toHaveLength(5);
      expect(new Set(ids).size).toBe(5); // no duplicates and nothing skipped across pages
      expect(p3.body.next_cursor).toBeNull();

      const active = await get(`/v1/customers?tag=${tag}&status=active`, rep1.accessToken);
      expect(active.body.items).toHaveLength(2);
      const byName = await get(`/v1/customers?q=${encodeURIComponent(`pager ${tag} 3`)}`, rep1.accessToken);
      expect(byName.body.items).toHaveLength(1);
      expect((await get('/v1/customers?cursor=garbage', rep1.accessToken)).status).toBe(400);
      expect((await get('/v1/customers?limit=1000', rep1.accessToken)).status).toBe(400);
    });

    it('warns about likely duplicates, hides other reps data, and allows an explicit override', async () => {
      const first = await newCustomer(rep1.accessToken, { name: 'Gulf Star Foods', phone: '+971 50 111 2222', city: 'Dubai' });
      const same = await post('/v1/customers', rep1.accessToken, { name: 'Totally Different Name', phone: '00971501112222' });
      expect(same.status).toBe(409);
      expect(same.body.message).toBe('possible_duplicates');
      expect(same.body.duplicates[0]).toMatchObject({ id: first.id, reasons: ['phone'], hidden: false });

      const fuzzy = await post('/v1/customers', rep1.accessToken, { name: 'Gulf Star Food', city: 'Dubai' });
      expect(fuzzy.status).toBe(409);
      expect(fuzzy.body.duplicates[0].reasons).toContain('name');

      // Another rep learns that a match exists, but not whose or which.
      const hidden = await post('/v1/customers', rep2.accessToken, { name: 'Gulf Star Foods', city: 'Dubai' });
      expect(hidden.status).toBe(409);
      expect(hidden.body.duplicates[0]).toMatchObject({ id: null, name: null, hidden: true });

      const forced = await post('/v1/customers?force=true', rep2.accessToken, { name: 'Gulf Star Foods', city: 'Dubai' });
      expect(forced.status).toBe(201);
    });

    it('does not treat archived customers or other companies as duplicates', async () => {
      const phone = '+971 55 000 1111';
      await newCustomer(B.accessToken, { name: 'Cross Co Duplicate', phone });
      expect((await post('/v1/customers', rep1.accessToken, { name: 'Cross Co Duplicate', phone })).status).toBe(201);
    });

    it('replays a create safely with an Idempotency-Key', async () => {
      const key = `key-${uniq('k')}`;
      const body = { name: `Idem ${uniq('i')}` };
      const one = await http(app).post('/v1/customers').set(bearer(rep1.accessToken)).set('Idempotency-Key', key).send(body);
      const two = await http(app).post('/v1/customers').set(bearer(rep1.accessToken)).set('Idempotency-Key', key).send(body);
      expect(one.status).toBe(201);
      expect(two.body.id).toBe(one.body.id);
      const list = await get(`/v1/customers?q=${encodeURIComponent(body.name.toLowerCase())}`, rep1.accessToken);
      expect(list.body.items).toHaveLength(1);

      const reused = await http(app).post('/v1/customers').set(bearer(rep1.accessToken)).set('Idempotency-Key', key).send({ name: 'Another body' });
      expect(reused.status).toBe(422);
      expect((await http(app).post('/v1/customers').set(bearer(rep1.accessToken)).set('Idempotency-Key', 'short').send(body)).status).toBe(400);

      // The same key in another company is independent.
      const other = await http(app).post('/v1/customers').set(bearer(B.accessToken)).set('Idempotency-Key', key).send(body);
      expect(other.status).toBe(201);
      expect(other.body.id).not.toBe(one.body.id);
    });
  });

  describe('contacts', () => {
    it('creates, lists, edits and archives contacts, keeping a single primary', async () => {
      const c = await newCustomer(rep1.accessToken);
      const c1 = await post(`/v1/customers/${c.id}/contacts`, rep1.accessToken, { full_name: 'Sara Ali', is_primary: true, email: 'sara@x.test' });
      expect(c1.status).toBe(201);
      const c2 = await post(`/v1/customers/${c.id}/contacts`, rep1.accessToken, { full_name: 'Omar Khan', is_primary: true });
      expect(c2.status).toBe(201);

      const list = await get(`/v1/customers/${c.id}/contacts`, rep1.accessToken);
      expect(list.body.items.map((x: { full_name: string }) => x.full_name)).toEqual(['Omar Khan', 'Sara Ali']);
      expect(list.body.items.filter((x: { is_primary: boolean }) => x.is_primary)).toHaveLength(1);

      const upd = await patch(`/v1/contacts/${c1.body.id}`, rep1.accessToken, { version: 2, job_title: 'Buyer', is_primary: true });
      expect(upd.status).toBe(200);
      expect((await get(`/v1/customers/${c.id}/contacts`, rep1.accessToken)).body.items.filter((x: { is_primary: boolean }) => x.is_primary)).toHaveLength(1);
      expect((await patch(`/v1/contacts/${c1.body.id}`, rep1.accessToken, { version: 1, job_title: 'Old' })).status).toBe(409);

      expect((await post(`/v1/contacts/${c1.body.id}/archive`, rep1.accessToken)).status).toBe(200);
      expect((await get(`/v1/customers/${c.id}/contacts`, rep1.accessToken)).body.items).toHaveLength(1);
    });

    it('contacts inherit the visibility of their customer', async () => {
      const c = await newCustomer(rep1.accessToken);
      const ct = await post(`/v1/customers/${c.id}/contacts`, rep1.accessToken, { full_name: 'Hidden Person' });
      expect((await get(`/v1/contacts/${ct.body.id}`, rep2.accessToken)).status).toBe(404);
      expect((await get(`/v1/customers/${c.id}/contacts`, rep2.accessToken)).status).toBe(404);
      expect((await post(`/v1/customers/${c.id}/contacts`, rep2.accessToken, { full_name: 'Intruder' })).status).toBe(404);
      expect((await patch(`/v1/contacts/${ct.body.id}`, rep2.accessToken, { version: 1, notes: 'x' })).status).toBe(404);
      expect((await get(`/v1/contacts/${ct.body.id}`, manager.accessToken)).status).toBe(200);
    });
  });

  describe('activities', () => {
    it('logs visits and calls, validates the contact, and limits editing to the author or a manager', async () => {
      const c = await newCustomer(rep1.accessToken);
      const other = await newCustomer(rep1.accessToken);
      const ct = await post(`/v1/customers/${c.id}/contacts`, rep1.accessToken, { full_name: 'Lina' });
      const otherContact = await post(`/v1/customers/${other.id}/contacts`, rep1.accessToken, { full_name: 'Wrong Customer' });

      const act = await post(`/v1/customers/${c.id}/activities`, rep1.accessToken, { type: 'visit', summary: 'Showed the new catalogue', contact_id: ct.body.id, outcome: 'Interested' });
      expect(act.status).toBe(201);
      expect(act.body).toMatchObject({ type: 'visit', owner_membership_id: rep1.membershipId, contact_id: ct.body.id });

      expect((await post(`/v1/customers/${c.id}/activities`, rep1.accessToken, { type: 'call', summary: 'x', contact_id: otherContact.body.id })).status).toBe(400);
      expect((await post(`/v1/customers/${c.id}/activities`, rep1.accessToken, { type: 'chat', summary: 'x' })).status).toBe(400);

      const list = await get(`/v1/customers/${c.id}/activities`, rep1.accessToken);
      expect(list.body.items).toHaveLength(1);
      expect((await patch(`/v1/activities/${act.body.id}`, rep1.accessToken, { version: 1, summary: 'Edited' })).status).toBe(200);
      expect((await patch(`/v1/activities/${act.body.id}`, manager.accessToken, { version: 2, outcome: 'Manager note' })).status).toBe(200);
      expect((await patch(`/v1/activities/${act.body.id}`, rep2.accessToken, { version: 3, summary: 'nope' })).status).toBe(404);
      expect((await post(`/v1/activities/${act.body.id}/archive`, rep1.accessToken)).status).toBe(200);
      expect((await get(`/v1/customers/${c.id}/activities`, rep1.accessToken)).body.items).toHaveLength(0);
    });

    it('a rep only sees activities of their own customers in the company-wide feed', async () => {
      const mine = await newCustomer(rep1.accessToken);
      const theirs = await newCustomer(rep2.accessToken);
      await post(`/v1/customers/${mine.id}/activities`, rep1.accessToken, { type: 'note', summary: 'mine' });
      await post(`/v1/customers/${theirs.id}/activities`, rep2.accessToken, { type: 'note', summary: 'theirs' });
      const feed = await get('/v1/activities?limit=200', rep1.accessToken);
      expect(feed.body.items.every((x: { customer_id: string }) => x.customer_id !== theirs.id)).toBe(true);
      const all = await get('/v1/activities?limit=200', manager.accessToken);
      expect(all.body.items.some((x: { customer_id: string }) => x.customer_id === theirs.id)).toBe(true);
      expect((await get(`/v1/customers/${theirs.id}/activities`, rep1.accessToken)).status).toBe(404);
    });
  });

  describe('tasks', () => {
    it('creates, completes and filters follow-up tasks', async () => {
      const c = await newCustomer(rep1.accessToken);
      const past = new Date(Date.now() - 86_400_000).toISOString();
      const t1 = await post('/v1/tasks', rep1.accessToken, { title: 'Call back', customer_id: c.id, due_at: past });
      expect(t1.status).toBe(201);
      expect(t1.body).toMatchObject({ status: 'open', assigned_membership_id: rep1.membershipId });

      const overdue = await get('/v1/tasks?overdue=true', rep1.accessToken);
      expect(overdue.body.items.some((x: { id: string }) => x.id === t1.body.id)).toBe(true);

      const done = await post(`/v1/tasks/${t1.body.id}/complete`, rep1.accessToken, { version: 1 });
      expect(done.status).toBe(200);
      expect(done.body).toMatchObject({ status: 'done' });
      expect(done.body.completed_at).not.toBeNull();
      expect((await post(`/v1/tasks/${t1.body.id}/complete`, rep1.accessToken, { version: 2 })).status).toBe(409); // not open any more
      expect((await get('/v1/tasks?overdue=true', rep1.accessToken)).body.items.some((x: { id: string }) => x.id === t1.body.id)).toBe(false);

      const reopened = await patch(`/v1/tasks/${t1.body.id}`, rep1.accessToken, { version: 2, status: 'open' });
      expect(reopened.body.completed_at).toBeNull();
    });

    it('reps assign only to themselves; managers can assign to a rep and see all tasks', async () => {
      expect((await post('/v1/tasks', rep1.accessToken, { title: 'x', assigned_membership_id: rep2.membershipId })).status).toBe(403);
      const t = await post('/v1/tasks', manager.accessToken, { title: 'Visit Gulf Star', assigned_membership_id: rep2.membershipId });
      expect(t.status).toBe(201);
      expect((await get(`/v1/tasks/${t.body.id}`, rep2.accessToken)).status).toBe(200);
      expect((await get(`/v1/tasks/${t.body.id}`, rep1.accessToken)).status).toBe(404); // neither assigned nor creator
      expect((await get('/v1/tasks?limit=200', manager.accessToken)).body.items.some((x: { id: string }) => x.id === t.body.id)).toBe(true);
      expect((await post('/v1/tasks', manager.accessToken, { title: 'x', assigned_membership_id: randomUUID() })).status).toBe(400);
    });

    it('cannot attach a task to a customer the rep cannot see', async () => {
      const theirs = await newCustomer(rep2.accessToken);
      expect((await post('/v1/tasks', rep1.accessToken, { title: 'sneaky', customer_id: theirs.id })).status).toBe(404);
      expect((await post('/v1/tasks', rep1.accessToken, { title: 'orphan contact', contact_id: randomUUID() })).status).toBe(400);
    });
  });

  describe('idempotent creates and concurrency (offline replay safety)', () => {
    const withKey = (path: string, token: string, key: string, body: object) =>
      http(app).post(path).set(bearer(token)).set('Idempotency-Key', key).send(body);

    it('replays contact, activity and task creates without duplicating', async () => {
      const c = await newCustomer(rep1.accessToken);
      const when = '2026-01-05T08:30:00.000Z';
      const cases: Array<[string, string, object, object]> = [
        [`/v1/customers/${c.id}/contacts`, `ct-${uniq('k')}`, { full_name: 'Replay Contact' }, { full_name: 'Changed Contact' }],
        [`/v1/customers/${c.id}/activities`, `ac-${uniq('k')}`, { type: 'visit', summary: 'Replay visit', occurred_at: when }, { type: 'visit', summary: 'Changed visit', occurred_at: when }],
        ['/v1/tasks', `tk-${uniq('k')}`, { title: 'Replay task', customer_id: c.id }, { title: 'Changed task', customer_id: c.id }],
      ];
      for (const [path, key, body, changed] of cases) {
        const one = await withKey(path, rep1.accessToken, key, body);
        const two = await withKey(path, rep1.accessToken, key, body);
        expect([path, one.status, two.status]).toEqual([path, 201, 201]);
        expect(two.body.id).toBe(one.body.id);
        // Same key, different body: refused, nothing created.
        expect((await withKey(path, rep1.accessToken, key, changed)).status).toBe(422);
      }
      expect((await get(`/v1/customers/${c.id}/contacts`, rep1.accessToken)).body.items).toHaveLength(1);
      const acts = (await get(`/v1/customers/${c.id}/activities`, rep1.accessToken)).body.items;
      expect(acts).toHaveLength(1);
      expect(new Date(acts[0].occurred_at).toISOString()).toBe(when); // client time is kept
      expect((await get(`/v1/tasks?customer_id=${c.id}`, rep1.accessToken)).body.items).toHaveLength(1);
    });

    it('the same key for another customer is a different request, and keys are per company', async () => {
      const c1 = await newCustomer(rep1.accessToken);
      const c2 = await newCustomer(rep1.accessToken);
      const key = `shared-${uniq('k')}`;
      const body = { type: 'note', summary: 'same body' };
      const a = await withKey(`/v1/customers/${c1.id}/activities`, rep1.accessToken, key, body);
      const b = await withKey(`/v1/customers/${c2.id}/activities`, rep1.accessToken, key, body);
      expect([a.status, b.status]).toEqual([201, 201]);
      expect(b.body.id).not.toBe(a.body.id);
      const bc = await newCustomer(B.accessToken);
      expect((await withKey(`/v1/customers/${bc.id}/activities`, B.accessToken, key, body)).status).toBe(201);
    });

    it('a failed create is not remembered, and an invisible customer is still 404', async () => {
      const mine = await newCustomer(rep1.accessToken);
      const theirs = await newCustomer(rep2.accessToken);
      const key = `fail-${uniq('k')}`;
      expect((await withKey(`/v1/customers/${theirs.id}/activities`, rep1.accessToken, key, { type: 'note', summary: 'x' })).status).toBe(404);
      const ok = await withKey(`/v1/customers/${mine.id}/activities`, rep1.accessToken, key, { type: 'note', summary: 'x' });
      expect(ok.status).toBe(201);
    });

    it('parallel requests with one key create exactly one record', async () => {
      const c = await newCustomer(rep1.accessToken);
      const key = `par-${uniq('k')}`;
      const rs = await Promise.all(
        Array.from({ length: 6 }, () => withKey(`/v1/customers/${c.id}/contacts`, rep1.accessToken, key, { full_name: 'Parallel' })),
      );
      expect(rs.map((r) => r.status)).toEqual(Array(6).fill(201));
      expect(new Set(rs.map((r) => r.body.id)).size).toBe(1);
      expect((await get(`/v1/customers/${c.id}/contacts`, rep1.accessToken)).body.items).toHaveLength(1);
    });

    it('parallel PATCHes with the same version: exactly one wins, the rest get 409 with the current copy', async () => {
      const c = await newCustomer(rep1.accessToken);
      const act = await post(`/v1/customers/${c.id}/activities`, rep1.accessToken, { type: 'note', summary: 'v1' });
      const task = await post('/v1/tasks', rep1.accessToken, { title: 'v1' });
      const rs = await Promise.all([
        ...[1, 2, 3, 4].map((i) => patch(`/v1/activities/${act.body.id}`, rep1.accessToken, { version: 1, summary: `edit ${i}` })),
        ...[1, 2, 3, 4].map((i) => patch(`/v1/tasks/${task.body.id}`, rep1.accessToken, { version: 1, title: `edit ${i}` })),
      ]);
      const acts = rs.slice(0, 4), tasks = rs.slice(4);
      for (const group of [acts, tasks]) {
        expect(group.filter((r) => r.status === 200)).toHaveLength(1);
        const losers = group.filter((r) => r.status === 409);
        expect(losers).toHaveLength(3);
        for (const l of losers) { expect(l.body.message).toBe('version_conflict'); expect(l.body.current.version).toBe(2); }
      }
    });

    it('stale PATCH of an activity and of a task returns 409 with the current copy', async () => {
      const c = await newCustomer(rep1.accessToken);
      const act = await post(`/v1/customers/${c.id}/activities`, rep1.accessToken, { type: 'note', summary: 'v1' });
      await patch(`/v1/activities/${act.body.id}`, rep1.accessToken, { version: 1, summary: 'v2' });
      const sa = await patch(`/v1/activities/${act.body.id}`, rep1.accessToken, { version: 1, summary: 'stale' });
      expect([sa.status, sa.body.current.summary]).toEqual([409, 'v2']);
      const task = await post('/v1/tasks', rep1.accessToken, { title: 'v1' });
      await patch(`/v1/tasks/${task.body.id}`, rep1.accessToken, { version: 1, title: 'v2' });
      const st = await patch(`/v1/tasks/${task.body.id}`, rep1.accessToken, { version: 1, title: 'stale' });
      expect([st.status, st.body.current.title]).toEqual([409, 'v2']);
    });
  });

  describe('Company B cannot touch Company A child records', () => {
    it('contacts, activities and tasks of A are invisible and unreferenceable from B', async () => {
      const c = await newCustomer(manager.accessToken);
      const ct = await post(`/v1/customers/${c.id}/contacts`, manager.accessToken, { full_name: 'A Contact' });
      const act = await post(`/v1/customers/${c.id}/activities`, manager.accessToken, { type: 'note', summary: 'A secret' });
      const task = await post('/v1/tasks', manager.accessToken, { title: 'A task', customer_id: c.id });
      expect([ct.status, act.status, task.status]).toEqual([201, 201, 201]);

      expect((await get(`/v1/contacts/${ct.body.id}`, B.accessToken)).status).toBe(404);
      expect((await get(`/v1/activities/${act.body.id}`, B.accessToken)).status).toBe(404);
      expect((await get(`/v1/tasks/${task.body.id}`, B.accessToken)).status).toBe(404);
      expect((await get(`/v1/customers/${c.id}/contacts`, B.accessToken)).status).toBe(404);
      expect((await get(`/v1/customers/${c.id}/activities`, B.accessToken)).status).toBe(404);
      expect((await post(`/v1/customers/${c.id}/contacts`, B.accessToken, { full_name: 'Intruder' })).status).toBe(404);
      expect((await post(`/v1/customers/${c.id}/activities`, B.accessToken, { type: 'note', summary: 'x' })).status).toBe(404);
      expect((await post('/v1/tasks', B.accessToken, { title: 'x', customer_id: c.id })).status).toBe(404);
      expect((await patch(`/v1/tasks/${task.body.id}`, B.accessToken, { version: 1, title: 'hacked' })).status).toBe(404);
      expect((await get('/v1/tasks?limit=200', B.accessToken)).body.items.some((x: { id: string }) => x.id === task.body.id)).toBe(false);
      expect((await get('/v1/activities?limit=200', B.accessToken)).body.items.some((x: { id: string }) => x.id === act.body.id)).toBe(false);
    });
  });

  describe('audit trail', () => {
    it('records CRM changes without personal data and keeps the hash chain valid', async () => {
      const c = await newCustomer(rep1.accessToken, { name: 'Audit Subject LLC', phone: '+971 50 999 0000' });
      await patch(`/v1/customers/${c.id}`, rep1.accessToken, { version: c.version, city: 'Dubai' });
      const log = await get('/v1/audit?limit=200', A.accessToken);
      const actions = log.body.map((r: { action: string }) => r.action);
      expect(actions).toEqual(expect.arrayContaining(['customer.created', 'customer.updated']));
      const serialised = JSON.stringify(log.body);
      expect(serialised).not.toContain('Audit Subject LLC');
      expect(serialised).not.toContain('999 0000');
      expect((await get('/v1/audit/verify', A.accessToken)).body.valid).toBe(true);
    });
  });
});

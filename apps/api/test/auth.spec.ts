import { INestApplication } from '@nestjs/common';
import { authenticator } from 'otplib';
import { Pool } from 'pg';
import { appPool, bearer, bootApp, Company, http, login, PASSWORD, registerCompany, uniq } from './helpers';

describe('Authentication', () => {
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

  it('registers a company and stores an Argon2id hash (never the password)', async () => {
    const c = await registerCompany(app, 'hash');
    const r = await pool.query("SELECT password_hash FROM users WHERE id = $1 AND false OR id = $1", [c.userId]).catch(() => null);
    // users is RLS-protected by app.user_id; read it inside a user-scoped transaction
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      await client.query("SELECT set_config('app.user_id', $1, true)", [c.userId]);
      const row = (await client.query('SELECT password_hash FROM users WHERE id = $1', [c.userId])).rows[0];
      await client.query('ROLLBACK');
      expect(row.password_hash.startsWith('$argon2id$')).toBe(true);
      expect(row.password_hash).not.toContain(PASSWORD);
    } finally {
      client.release();
    }
    expect(r === null || r.rows.length >= 0).toBe(true);
  });

  it('rejects short passwords and duplicate emails', async () => {
    const short = await http(app).post('/v1/auth/register').send({ companyName: 'Short Co', email: `${uniq('s')}@example.test`, password: 'short' });
    expect(short.status).toBe(400);
    const c = await registerCompany(app, 'dup');
    const dup = await http(app).post('/v1/auth/register').send({ companyName: 'Dup Two', email: c.email, password: PASSWORD });
    expect(dup.status).toBe(409);
  });

  it('login failures are generic: wrong password and unknown email look the same', async () => {
    const c = await registerCompany(app, 'generic');
    const wrong = await login(app, c.email, 'Wrong-Password-12345');
    const unknown = await login(app, `${uniq('nobody')}@example.test`, 'Wrong-Password-12345');
    expect(wrong.status).toBe(401);
    expect(unknown.status).toBe(401);
    expect(wrong.body.message).toBe(unknown.body.message);
  });

  it('locks the account after 5 failed attempts, even for the right password', async () => {
    const c = await registerCompany(app, 'lock');
    for (let i = 0; i < 5; i++) expect((await login(app, c.email, 'Wrong-Password-12345')).status).toBe(401);
    const locked = await login(app, c.email, PASSWORD);
    expect(locked.status).toBe(401);
  });

  it('refresh rotates tokens and reuse of an old token revokes the whole family', async () => {
    const c = await registerCompany(app, 'refresh');
    const first = await http(app).post('/v1/auth/refresh').send({ refreshToken: c.refreshToken });
    expect(first.status).toBe(200);
    expect(first.body.refreshToken).not.toBe(c.refreshToken);
    // replaying the already-used token is treated as theft
    const replay = await http(app).post('/v1/auth/refresh').send({ refreshToken: c.refreshToken });
    expect(replay.status).toBe(401);
    // ...and the legitimately rotated token is now dead too
    const afterReuse = await http(app).post('/v1/auth/refresh').send({ refreshToken: first.body.refreshToken });
    expect(afterReuse.status).toBe(401);
  });

  it('rejects malformed and forged refresh tokens', async () => {
    const c = await registerCompany(app, 'badrt');
    for (const t of ['nonsense', `${c.tenantId}.${c.tenantId}.deadbeef`, `${c.refreshToken}x`]) {
      expect((await http(app).post('/v1/auth/refresh').send({ refreshToken: t })).status).toBe(401);
    }
  });

  describe('TOTP MFA', () => {
    let c: Company;
    let secret: string;

    beforeAll(async () => {
      c = await registerCompany(app, 'mfa');
      const s = await http(app).post('/v1/auth/mfa/setup').set(bearer(c.accessToken));
      expect(s.status).toBe(201);
      secret = s.body.secret;
    });

    it('enabling with a wrong code fails, with the right code succeeds', async () => {
      expect((await http(app).post('/v1/auth/mfa/enable').set(bearer(c.accessToken)).send({ code: '000000' })).status).toBe(401);
      const ok = await http(app).post('/v1/auth/mfa/enable').set(bearer(c.accessToken)).send({ code: authenticator.generate(secret) });
      expect(ok.status).toBe(204);
    });

    it('password login now requires a second step; wrong code fails; right code issues tokens', async () => {
      const l = await login(app, c.email);
      expect(l.status).toBe(200);
      expect(l.body.mfaRequired).toBe(true);
      expect(l.body.accessToken).toBeUndefined();
      const bad = await http(app).post('/v1/auth/mfa/login').send({ mfaToken: l.body.mfaToken, code: '000000' });
      expect(bad.status).toBe(401);
      const good = await http(app).post('/v1/auth/mfa/login').send({ mfaToken: l.body.mfaToken, code: authenticator.generate(secret) });
      expect(good.status).toBe(200);
      expect(good.body.accessToken).toBeDefined();
    });

    it('the MFA token cannot be used as an access token', async () => {
      const l = await login(app, c.email);
      expect((await http(app).get('/v1/customers').set(bearer(l.body.mfaToken))).status).toBe(401);
    });

    it('the TOTP secret is stored encrypted, not in plaintext', async () => {
      const client = await pool.connect();
      try {
        await client.query('BEGIN');
        await client.query("SELECT set_config('app.user_id', $1, true)", [c.userId]);
        const row = (await client.query('SELECT totp_secret_enc FROM users WHERE id = $1', [c.userId])).rows[0];
        await client.query('ROLLBACK');
        expect(row.totp_secret_enc).toBeTruthy();
        expect(row.totp_secret_enc).not.toContain(secret);
      } finally {
        client.release();
      }
    });
  });
});

describe('Rate limiting', () => {
  it('throttles auth endpoints when the limit is exceeded', async () => {
    const prev = process.env.AUTH_RATE_LIMIT;
    process.env.AUTH_RATE_LIMIT = '3';
    const app = await bootApp();
    try {
      const statuses: number[] = [];
      for (let i = 0; i < 6; i++) {
        statuses.push((await http(app).post('/v1/auth/login').send({ email: 'x@example.test', password: 'whatever-123456' })).status);
      }
      expect(statuses).toContain(429);
    } finally {
      await app.close();
      process.env.AUTH_RATE_LIMIT = prev;
    }
  });
});

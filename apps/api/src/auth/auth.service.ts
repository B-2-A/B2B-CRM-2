import { BadRequestException, ConflictException, Injectable, Logger, UnauthorizedException } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { hash, verify } from '@node-rs/argon2';
import { randomUUID } from 'node:crypto';
import { authenticator } from 'otplib';
import { PoolClient } from 'pg';
import { AuditService } from '../audit/audit.service';
import { decryptField, encryptField, randomSecret, safeEqualHex, sha256Hex } from '../common/crypto';
import { getConfig } from '../config/env';
import { DbService } from '../db/db.service';
import type { AuthContext, TokenPair } from './auth.types';
import type { ChangePasswordDto, LoginDto, MfaLoginDto, RefreshDto, RegisterDto } from './auth.dto';
import { DEFAULT_ROLES } from './permissions';

/** OWASP-recommended Argon2id parameters (19 MiB, t=2, p=1). Algorithm defaults to Argon2id. */
export const ARGON2_OPTIONS = { memoryCost: 19456, timeCost: 2, parallelism: 1 } as const;

const MAX_FAILED_LOGINS = 5;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const invalid = () => new UnauthorizedException('Invalid credentials');

authenticator.options = { window: 1 };

interface UserRow {
  id: string;
  email: string;
  password_hash: string;
  status: string;
  locked_until: Date | null;
  mfa_enabled: boolean;
  totp_secret_enc: string | null;
}

interface SessionSubject {
  userId: string;
  tenantId: string;
  membershipId: string;
  ip?: string;
}

function slugify(name: string): string {
  return name
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 60);
}

@Injectable()
export class AuthService {
  private readonly log = new Logger(AuthService.name);
  private readonly cfg = getConfig();
  private dummyHash?: Promise<string>;

  constructor(
    private readonly db: DbService,
    private readonly jwt: JwtService,
    private readonly audit: AuditService,
  ) {}

  // ------------------------------------------------------------------ registration
  async register(dto: RegisterDto, ip?: string): Promise<TokenPair> {
    const slug = dto.slug ?? slugify(dto.companyName);
    if (!/^[a-z0-9][a-z0-9-]{1,62}$/.test(slug)) throw new ConflictException('Please provide a valid company slug');
    const tenantId = randomUUID();
    const userId = randomUUID();
    const membershipId = randomUUID();
    const passwordHash = await hash(dto.password, ARGON2_OPTIONS);
    try {
      return await this.db.tx({ tenantId, userId }, async (c) => {
        await c.query('INSERT INTO tenants (id, name, slug) VALUES ($1,$2,$3)', [tenantId, dto.companyName, slug]);
        await c.query('INSERT INTO users (id, email, password_hash) VALUES ($1,$2,$3)', [userId, dto.email.toLowerCase(), passwordHash]);
        const adminRoleId = await this.seedRoles(c, tenantId);
        await c.query('INSERT INTO memberships (id, tenant_id, user_id, role_id) VALUES ($1,$2,$3,$4)', [membershipId, tenantId, userId, adminRoleId]);
        await this.audit.record(c, { tenantId, actorUserId: userId, action: 'tenant.registered', entityType: 'tenant', entityId: tenantId, ip });
        return this.createSession(c, { userId, tenantId, membershipId, ip });
      });
    } catch (e) {
      if ((e as { code?: string }).code === '23505') throw new ConflictException('Company slug or email is already registered');
      throw e;
    }
  }

  /** Creates the default roles for a new tenant and returns the admin role id. */
  private async seedRoles(c: PoolClient, tenantId: string): Promise<string> {
    let adminRoleId = '';
    for (const [key, tpl] of Object.entries(DEFAULT_ROLES)) {
      const roleId = randomUUID();
      await c.query('INSERT INTO roles (id, tenant_id, key, name, is_system) VALUES ($1,$2,$3,$4,true)', [roleId, tenantId, key, tpl.name]);
      await c.query(
        `INSERT INTO role_permissions (tenant_id, role_id, permission_key)
         SELECT $1, $2, unnest($3::text[])`,
        [tenantId, roleId, tpl.permissions],
      );
      if (key === 'admin') adminRoleId = roleId;
    }
    return adminRoleId;
  }

  // ------------------------------------------------------------------ login
  async login(dto: LoginDto, ip?: string): Promise<TokenPair | { mfaRequired: true; mfaToken: string }> {
    const email = dto.email.toLowerCase();
    const user = (await this.db.tx({}, (c) => c.query<UserRow>('SELECT * FROM auth_find_user($1)', [email]))).rows[0];

    if (!user || user.status !== 'active') {
      await verify(await this.getDummyHash(), dto.password).catch(() => false); // equalize timing
      throw invalid();
    }
    if (user.locked_until && user.locked_until.getTime() > Date.now()) {
      this.log.warn(`login rejected: account locked (user ${user.id})`);
      throw invalid();
    }
    const ok = await verify(user.password_hash, dto.password).catch(() => false);
    if (!ok) {
      await this.registerFailure(user.id, 'bad_password', ip);
      throw invalid();
    }

    const memberships = (
      await this.db.tx({ userId: user.id }, async (c) => {
        await c.query('UPDATE users SET failed_login_count = 0, locked_until = NULL, updated_at = now() WHERE id = $1', [user.id]);
        return c.query<{ mid: string; tenant_id: string; slug: string; name: string }>(
          `SELECT m.id AS mid, m.tenant_id, t.slug, t.name
             FROM memberships m JOIN tenants t ON t.id = m.tenant_id
            WHERE m.user_id = $1 AND m.status = 'active' AND t.status = 'active'`,
          [user.id],
        );
      })
    ).rows;

    let chosen = dto.tenantSlug ? memberships.find((m) => m.slug === dto.tenantSlug!.toLowerCase()) : undefined;
    if (!dto.tenantSlug && memberships.length === 1) chosen = memberships[0];
    if (!dto.tenantSlug && memberships.length > 1) {
      throw new ConflictException({ code: 'TENANT_SELECTION_REQUIRED', tenants: memberships.map((m) => ({ slug: m.slug, name: m.name })) });
    }
    if (!chosen) throw invalid();

    if (user.mfa_enabled) {
      const mfaToken = await this.jwt.signAsync(
        { sub: user.id, tid: chosen.tenant_id, mid: chosen.mid, typ: 'mfa' },
        { secret: this.cfg.jwt.secret, expiresIn: 300 },
      );
      return { mfaRequired: true, mfaToken };
    }
    return this.finishLogin({ userId: user.id, tenantId: chosen.tenant_id, membershipId: chosen.mid, ip }, false);
  }

  async mfaLogin(dto: MfaLoginDto, ip?: string): Promise<TokenPair> {
    let claims: { sub: string; tid: string; mid: string; typ: string };
    try {
      claims = await this.jwt.verifyAsync(dto.mfaToken, { secret: this.cfg.jwt.secret, algorithms: ['HS256'] });
    } catch {
      throw invalid();
    }
    if (claims.typ !== 'mfa') throw invalid();

    const user = (
      await this.db.tx({ tenantId: claims.tid, userId: claims.sub }, (c) =>
        c.query<UserRow>('SELECT * FROM users WHERE id = $1', [claims.sub]),
      )
    ).rows[0];
    if (!user || user.status !== 'active' || !user.mfa_enabled || !user.totp_secret_enc) throw invalid();
    if (user.locked_until && user.locked_until.getTime() > Date.now()) throw invalid();

    const secret = decryptField(user.totp_secret_enc, this.cfg.fieldKey);
    if (!authenticator.verify({ token: dto.code, secret })) {
      await this.registerFailure(user.id, 'bad_mfa_code', ip);
      throw invalid();
    }
    return this.finishLogin({ userId: user.id, tenantId: claims.tid, membershipId: claims.mid, ip }, true);
  }

  private async finishLogin(s: SessionSubject, mfa: boolean): Promise<TokenPair> {
    return this.db.tx({ tenantId: s.tenantId, userId: s.userId }, async (c) => {
      const m = await c.query(
        `SELECT 1 FROM memberships m JOIN tenants t ON t.id = m.tenant_id
          WHERE m.id = $1 AND m.user_id = $2 AND m.status = 'active' AND t.status = 'active'`,
        [s.membershipId, s.userId],
      );
      if (!m.rowCount) throw invalid();
      await this.audit.record(c, { tenantId: s.tenantId, actorUserId: s.userId, action: 'auth.login', ip: s.ip, metadata: { mfa } });
      return this.createSession(c, s);
    });
  }

  /**
   * Counts a failed credential check, locks the account at the threshold, and writes audit rows
   * (auth.login_failed, and auth.account_locked when this very failure starts the lock) into every company the
   * user belongs to, so each company's admins can see attacks on their members.
   *
   * Atomic: the UPDATE only matches while the account is NOT locked, and it row-locks the user, so parallel
   * requests are serialised. The request that reaches the threshold sets the lock; every request after it
   * (including ones that were already in flight) matches no row and writes nothing. So at most
   * MAX_FAILED_LOGINS failure rows and exactly one lockout row exist per lock period. When a lock has expired
   * the counter restarts at 1 (it used to keep counting, so one wrong password re-locked the account).
   *
   * Error handling: a failure to update the counter propagates (the login fails with an error, as before; the
   * lockout control must not fail silently). Writing the audit rows is best effort: it is logged, never
   * changes the login answer, and is per company (an error in one company can leave earlier companies written
   * and later ones not). Unknown e-mails have no company and are not audited.
   */
  private async registerFailure(userId: string, reason: 'bad_password' | 'bad_mfa_code', ip?: string): Promise<void> {
    const r = await this.db.tx({ userId }, (c) =>
      c.query<{ failed_login_count: number; just_locked: boolean }>(
        `WITH cur AS (
           SELECT id,
                  CASE WHEN locked_until IS NOT NULL AND locked_until <= now() THEN 1 ELSE failed_login_count + 1 END AS n
             FROM users
            WHERE id = $1 AND (locked_until IS NULL OR locked_until <= now())
              FOR UPDATE
         )
         UPDATE users u
            SET failed_login_count = cur.n,
                locked_until = CASE WHEN cur.n >= $2 THEN now() + interval '15 minutes' ELSE NULL END,
                updated_at = now()
           FROM cur
          WHERE u.id = cur.id
      RETURNING u.failed_login_count, (u.failed_login_count >= $2) AS just_locked`,
        [userId, MAX_FAILED_LOGINS],
      ),
    );
    const row = r.rows[0];
    if (!row) return; // already locked (a parallel request got there first): nothing to count or audit

    try {
      const tenants = (
        await this.db.tx({ userId }, (c) =>
          c.query<{ tenant_id: string }>(
            `SELECT m.tenant_id FROM memberships m JOIN tenants t ON t.id = m.tenant_id
              WHERE m.user_id = $1 AND m.status = 'active' AND t.status = 'active'`,
            [userId],
          ),
        )
      ).rows;
      for (const { tenant_id } of tenants) {
        await this.db.tx({ tenantId: tenant_id, userId }, async (c) => {
          await this.audit.record(c, {
            tenantId: tenant_id, actorUserId: userId, action: 'auth.login_failed', ip,
            metadata: { reason, consecutive_failures: row.failed_login_count },
          });
          if (row.just_locked) {
            await this.audit.record(c, {
              tenantId: tenant_id, actorUserId: userId, action: 'auth.account_locked', ip,
              metadata: { minutes: 15 },
            });
          }
        });
      }
    } catch (e) {
      this.log.error(`could not record login failure in the audit log: ${(e as Error).message}`);
    }
  }

  private getDummyHash(): Promise<string> {
    this.dummyHash ??= hash(randomSecret(), ARGON2_OPTIONS);
    return this.dummyHash;
  }

  // ------------------------------------------------------------------ sessions
  /** Issues an access token + rotating refresh token. Must run inside a tenant-scoped transaction. */
  private async createSession(c: PoolClient, s: SessionSubject, familyId?: string): Promise<TokenPair> {
    const tokenId = randomUUID();
    const family = familyId ?? randomUUID();
    const secret = randomSecret();
    await c.query(
      `INSERT INTO refresh_tokens (id, tenant_id, user_id, membership_id, family_id, token_hash, expires_at)
       VALUES ($1,$2,$3,$4,$5,$6, now() + make_interval(days => $7))`,
      [tokenId, s.tenantId, s.userId, s.membershipId, family, sha256Hex(secret), this.cfg.refreshTtlDays],
    );
    const accessToken = await this.jwt.signAsync(
      { sub: s.userId, tid: s.tenantId, mid: s.membershipId, sid: family, typ: 'access' },
      { secret: this.cfg.jwt.secret, expiresIn: this.cfg.jwt.ttlSeconds },
    );
    return { accessToken, refreshToken: `${s.tenantId}.${tokenId}.${secret}`, expiresIn: this.cfg.jwt.ttlSeconds, tokenType: 'Bearer' };
  }

  /**
   * Refresh-token rotation with reuse detection. The tenant prefix in the token is only used to open
   * the row-level-security context; authority comes from matching the stored secret hash.
   */
  async refresh(dto: RefreshDto, ip?: string): Promise<TokenPair> {
    const [tenantId, tokenId, secret] = dto.refreshToken.split('.');
    if (!secret || !UUID_RE.test(tenantId) || !UUID_RE.test(tokenId)) throw new UnauthorizedException('Invalid refresh token');

    const out = await this.db.tx({ tenantId }, async (c): Promise<TokenPair | null> => {
      const r = (await c.query('SELECT * FROM refresh_tokens WHERE id = $1 FOR UPDATE', [tokenId])).rows[0];
      if (!r || !safeEqualHex(r.token_hash, sha256Hex(secret))) return null;
      if (r.revoked_at || r.expires_at.getTime() < Date.now()) return null;

      const revokeFamily = () =>
        c.query('UPDATE refresh_tokens SET revoked_at = now() WHERE family_id = $1 AND revoked_at IS NULL', [r.family_id]);

      if (r.used_at) {
        // A rotated token was presented again: assume theft and kill the whole session family.
        await revokeFamily();
        await this.audit.record(c, { tenantId, actorUserId: r.user_id, action: 'auth.refresh_reuse_detected', ip });
        return null;
      }
      const m = await c.query(
        `SELECT 1 FROM memberships m JOIN users u ON u.id = m.user_id JOIN tenants t ON t.id = m.tenant_id
          WHERE m.id = $1 AND m.status = 'active' AND u.status = 'active' AND t.status = 'active'`,
        [r.membership_id],
      );
      if (!m.rowCount) {
        await revokeFamily();
        return null;
      }
      await c.query('UPDATE refresh_tokens SET used_at = now() WHERE id = $1', [r.id]);
      return this.createSession(c, { userId: r.user_id, tenantId, membershipId: r.membership_id, ip }, r.family_id);
    });
    if (!out) throw new UnauthorizedException('Invalid refresh token');
    return out;
  }

  async logout(auth: AuthContext, ip?: string): Promise<void> {
    await this.db.tx({ tenantId: auth.tenantId, userId: auth.userId }, async (c) => {
      await c.query('UPDATE refresh_tokens SET revoked_at = now() WHERE family_id = $1 AND revoked_at IS NULL', [auth.sessionId]);
      await this.audit.record(c, { tenantId: auth.tenantId, actorUserId: auth.userId, action: 'auth.logout', ip });
    });
  }

  /**
   * Self-service password change. Needs the current password (a stolen access token alone is not enough),
   * refuses an unchanged password, and revokes all other sessions of the user in this company so a thief
   * holding an old refresh token is cut off. The current session stays signed in.
   * Limit: row-level security scopes revocation to the current company; sessions in other companies the
   * same person belongs to are not revoked.
   */
  async changePassword(auth: AuthContext, dto: ChangePasswordDto, ip?: string): Promise<void> {
    const user = (await this.db.tx({ tenantId: auth.tenantId, userId: auth.userId }, (c) =>
      c.query<UserRow>('SELECT * FROM users WHERE id = $1', [auth.userId]))).rows[0];
    const ok = user ? await verify(user.password_hash, dto.currentPassword).catch(() => false) : false;
    if (!ok) throw new UnauthorizedException('Current password is incorrect');
    if (dto.currentPassword === dto.newPassword) throw new BadRequestException('The new password must be different');
    const newHash = await hash(dto.newPassword, ARGON2_OPTIONS);
    await this.db.tx({ tenantId: auth.tenantId, userId: auth.userId }, async (c) => {
      await c.query('UPDATE users SET password_hash = $2, updated_at = now() WHERE id = $1', [auth.userId, newHash]);
      const revoked = await c.query(
        'UPDATE refresh_tokens SET revoked_at = now() WHERE user_id = $1 AND family_id <> $2 AND revoked_at IS NULL',
        [auth.userId, auth.sessionId],
      );
      await this.audit.record(c, {
        tenantId: auth.tenantId, actorUserId: auth.userId, action: 'auth.password_changed', ip,
        metadata: { sessions_revoked: revoked.rowCount ?? 0 },
      });
    });
  }

  // ------------------------------------------------------------------ MFA (TOTP)
  async mfaSetup(auth: AuthContext): Promise<{ secret: string; otpauthUrl: string }> {
    return this.db.tx({ tenantId: auth.tenantId, userId: auth.userId }, async (c) => {
      const u = (await c.query<UserRow>('SELECT * FROM users WHERE id = $1 FOR UPDATE', [auth.userId])).rows[0];
      if (u.mfa_enabled) throw new ConflictException('MFA is already enabled');
      const secret = authenticator.generateSecret();
      await c.query('UPDATE users SET totp_secret_enc = $2, updated_at = now() WHERE id = $1', [auth.userId, encryptField(secret, this.cfg.fieldKey)]);
      await this.audit.record(c, { tenantId: auth.tenantId, actorUserId: auth.userId, action: 'auth.mfa_setup_started' });
      return { secret, otpauthUrl: authenticator.keyuri(u.email, 'FieldSalesCRM', secret) };
    });
  }

  async mfaEnable(auth: AuthContext, code: string): Promise<void> {
    await this.db.tx({ tenantId: auth.tenantId, userId: auth.userId }, async (c) => {
      const u = (await c.query<UserRow>('SELECT * FROM users WHERE id = $1 FOR UPDATE', [auth.userId])).rows[0];
      if (u.mfa_enabled || !u.totp_secret_enc) throw new ConflictException('MFA setup not started or already enabled');
      if (!authenticator.verify({ token: code, secret: decryptField(u.totp_secret_enc, this.cfg.fieldKey) })) {
        throw new UnauthorizedException('Invalid code');
      }
      await c.query('UPDATE users SET mfa_enabled = true, updated_at = now() WHERE id = $1', [auth.userId]);
      await this.audit.record(c, { tenantId: auth.tenantId, actorUserId: auth.userId, action: 'auth.mfa_enabled' });
    });
  }
}

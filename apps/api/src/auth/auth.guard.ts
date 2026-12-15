import { CanActivate, ExecutionContext, Injectable, ServiceUnavailableException, UnauthorizedException } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { JwtService } from '@nestjs/jwt';
import { getConfig } from '../config/env';
import { DbService } from '../db/db.service';
import type { AuthedRequest } from './auth.types';
import { IS_PUBLIC_KEY } from './decorators';

interface AccessClaims {
  sub: string;
  tid: string;
  mid: string;
  sid: string;
  typ: string;
}

/**
 * Authentication guard. The tenant comes ONLY from the signed token; role, permissions, account
 * status and session liveness are re-read from the database on every request so that role changes,
 * disabling a user and logout/revocation take effect immediately.
 */
@Injectable()
export class AuthGuard implements CanActivate {
  constructor(
    private readonly reflector: Reflector,
    private readonly jwt: JwtService,
    private readonly db: DbService,
  ) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    if (this.reflector.getAllAndOverride<boolean>(IS_PUBLIC_KEY, [context.getHandler(), context.getClass()])) return true;

    const req = context.switchToHttp().getRequest<AuthedRequest>();
    const header = req.headers.authorization;
    if (!header?.startsWith('Bearer ')) throw new UnauthorizedException('Authentication required');

    let claims: AccessClaims;
    try {
      claims = await this.jwt.verifyAsync<AccessClaims>(header.slice(7), {
        secret: getConfig().jwt.secret,
        algorithms: ['HS256'],
      });
    } catch {
      throw new UnauthorizedException('Invalid or expired token');
    }
    if (claims.typ !== 'access') throw new UnauthorizedException('Invalid or expired token');

    const row = await this.db
      .tx({ tenantId: claims.tid, userId: claims.sub }, async (c) => {
        const r = await c.query(
          `SELECT r.key AS role_key,
                  coalesce(array_agg(rp.permission_key) FILTER (WHERE rp.permission_key IS NOT NULL), '{}') AS perms,
                  EXISTS (SELECT 1 FROM refresh_tokens t
                           WHERE t.family_id = $3 AND t.revoked_at IS NULL AND t.expires_at > now()) AS session_live
             FROM memberships m
             JOIN users u   ON u.id = m.user_id AND u.status = 'active'
             JOIN tenants t ON t.id = m.tenant_id AND t.status = 'active'
             JOIN roles r   ON r.tenant_id = m.tenant_id AND r.id = m.role_id
             LEFT JOIN role_permissions rp ON rp.role_id = r.id
            WHERE m.id = $1 AND m.user_id = $2 AND m.status = 'active'
            GROUP BY r.key`,
          [claims.mid, claims.sub, claims.sid],
        );
        return r.rows[0] as { role_key: string; perms: string[]; session_live: boolean } | undefined;
      })
      .catch(() => {
        // A database outage is NOT a bad token: answering 401 would make clients sign the user out.
        throw new ServiceUnavailableException('Service temporarily unavailable');
      });

    if (!row || !row.session_live) throw new UnauthorizedException('Invalid or expired token');

    req.auth = {
      userId: claims.sub,
      tenantId: claims.tid,
      membershipId: claims.mid,
      sessionId: claims.sid,
      roleKey: row.role_key,
      permissions: row.perms,
    };
    return true;
  }
}

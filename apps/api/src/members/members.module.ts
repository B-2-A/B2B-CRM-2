import {
  BadRequestException,
  Body,
  Controller,
  ForbiddenException,
  Get,
  HttpCode,
  Injectable,
  Module,
  NotFoundException,
  Param,
  ParseUUIDPipe,
  Post,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import { hash } from '@node-rs/argon2';
import { Transform } from 'class-transformer';
import { IsEmail, IsString, Matches, MaxLength, MinLength } from 'class-validator';
import { randomUUID } from 'node:crypto';
import { AuditService } from '../audit/audit.service';
import { ARGON2_OPTIONS } from '../auth/auth.service';
import type { AuthContext } from '../auth/auth.types';
import { Auth, ClientIp, RequirePermissions } from '../auth/decorators';
import { DbService } from '../db/db.service';

export class CreateMemberDto {
  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value)) @IsEmail() @MaxLength(254) email!: string;
  @IsString() @MinLength(12) @MaxLength(128) password!: string;
  @IsString() @Matches(/^[a-z][a-z0-9_]{1,40}$/) roleKey!: string;
}

@Injectable()
export class MembersService {
  constructor(private readonly db: DbService, private readonly audit: AuditService) {}

  list(a: AuthContext) {
    return this.db.tx({ tenantId: a.tenantId, userId: a.userId }, async (c) => {
      const r = await c.query(
        `SELECT m.id, u.email, r.key AS role, m.status, m.created_at
           FROM memberships m JOIN users u ON u.id = m.user_id JOIN roles r ON r.tenant_id = m.tenant_id AND r.id = m.role_id
          ORDER BY m.created_at`,
      );
      return r.rows;
    });
  }

  async create(a: AuthContext, dto: CreateMemberDto, ip?: string) {
    const newUserId = randomUUID();
    const passwordHash = await hash(dto.password, ARGON2_OPTIONS);
    return this.db.tx({ tenantId: a.tenantId, userId: newUserId }, async (c) => {
      const role = (
        await c.query(
          `SELECT r.id, coalesce(array_agg(rp.permission_key) FILTER (WHERE rp.permission_key IS NOT NULL), '{}') AS perms
             FROM roles r LEFT JOIN role_permissions rp ON rp.role_id = r.id WHERE r.key = $1 GROUP BY r.id`,
          [dto.roleKey],
        )
      ).rows[0] as { id: string; perms: string[] } | undefined;
      if (!role) throw new BadRequestException('Unknown role');
      // No privilege escalation: you cannot grant a role holding permissions you do not have yourself.
      if (!role.perms.every((p) => a.permissions.includes(p))) throw new ForbiddenException('Cannot assign a role with more permissions than your own');

      await c.query('INSERT INTO users (id, email, password_hash) VALUES ($1,$2,$3)', [newUserId, dto.email.toLowerCase(), passwordHash]);
      const m = await c.query(
        'INSERT INTO memberships (tenant_id, user_id, role_id) VALUES ($1,$2,$3) RETURNING id, status, created_at',
        [a.tenantId, newUserId, role.id],
      );
      await this.audit.record(c, {
        tenantId: a.tenantId, actorUserId: a.userId, action: 'member.created', entityType: 'membership', entityId: m.rows[0].id,
        metadata: { role: dto.roleKey }, ip,
      });
      return { id: m.rows[0].id, email: dto.email.toLowerCase(), role: dto.roleKey, status: m.rows[0].status };
    });
  }

  disable(a: AuthContext, membershipId: string, ip?: string) {
    if (membershipId === a.membershipId) throw new BadRequestException('You cannot disable yourself');
    return this.db.tx({ tenantId: a.tenantId, userId: a.userId }, async (c) => {
      const r = await c.query(`UPDATE memberships SET status = 'disabled' WHERE id = $1 RETURNING id`, [membershipId]);
      if (!r.rows[0]) throw new NotFoundException('Member not found');
      await c.query('UPDATE refresh_tokens SET revoked_at = now() WHERE membership_id = $1 AND revoked_at IS NULL', [membershipId]);
      await this.audit.record(c, { tenantId: a.tenantId, actorUserId: a.userId, action: 'member.disabled', entityType: 'membership', entityId: membershipId, ip });
      return { id: membershipId, status: 'disabled' };
    });
  }

  revokeSessions(a: AuthContext, membershipId: string, ip?: string) {
    return this.db.tx({ tenantId: a.tenantId, userId: a.userId }, async (c) => {
      const exists = await c.query('SELECT 1 FROM memberships WHERE id = $1', [membershipId]);
      if (!exists.rowCount) throw new NotFoundException('Member not found');
      const r = await c.query('UPDATE refresh_tokens SET revoked_at = now() WHERE membership_id = $1 AND revoked_at IS NULL', [membershipId]);
      await this.audit.record(c, { tenantId: a.tenantId, actorUserId: a.userId, action: 'member.sessions_revoked', entityType: 'membership', entityId: membershipId, ip });
      return { revoked: r.rowCount };
    });
  }
}

@ApiTags('members')
@ApiBearerAuth()
@Controller('members')
export class MembersController {
  constructor(private readonly svc: MembersService) {}

  @RequirePermissions('members.read') @Get()
  list(@Auth() a: AuthContext) {
    return this.svc.list(a);
  }

  @RequirePermissions('members.manage') @Post()
  create(@Auth() a: AuthContext, @Body() dto: CreateMemberDto, @ClientIp() ip?: string) {
    return this.svc.create(a, dto, ip);
  }

  @RequirePermissions('members.manage') @HttpCode(200) @Post(':id/disable')
  disable(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string, @ClientIp() ip?: string) {
    return this.svc.disable(a, id, ip);
  }

  @RequirePermissions('members.manage') @HttpCode(200) @Post(':id/revoke-sessions')
  revoke(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string, @ClientIp() ip?: string) {
    return this.svc.revokeSessions(a, id, ip);
  }
}

@Module({ controllers: [MembersController], providers: [MembersService] })
export class MembersModule {}

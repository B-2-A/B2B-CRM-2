import {
  BadRequestException, Body, ConflictException, Controller, Get, HttpCode, Injectable, Module, NotFoundException,
  Headers, Param, ParseUUIDPipe, Patch, Post, Query,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import { Transform, Type } from 'class-transformer';
import { IsDateString, IsIn, IsInt, IsOptional, IsString, IsUUID, Length, Max, MaxLength, Min } from 'class-validator';
import type { PoolClient } from 'pg';
import { AuditService } from '../audit/audit.service';
import type { AuthContext } from '../auth/auth.types';
import { Auth, ClientIp, RequirePermissions } from '../auth/decorators';
import { assertCustomerVisible, readsAllCustomers, txCtx } from '../common/access';
import { IdempotencyService } from '../common/idempotency';
import { clampLimit, decodeCursor, keysetClause, toPage, tsText } from '../common/pagination';
import { UpdateBuilder } from '../common/sql';
import { DbService } from '../db/db.service';

const TYPES = ['visit', 'call', 'meeting', 'note'] as const;
const clean = ({ value }: { value: unknown }) => {
  if (typeof value !== 'string') return value;
  const t = value.trim();
  return t === '' ? null : t;
};

export class CreateActivityDto {
  @IsIn(TYPES) type!: (typeof TYPES)[number];
  @Transform(clean) @IsString() @Length(1, 4000) summary!: string;
  @IsOptional() @Transform(clean) @MaxLength(1000) outcome?: string | null;
  @IsOptional() @IsDateString() occurred_at?: string;
  @IsOptional() @IsUUID() contact_id?: string | null;
}

export class UpdateActivityDto {
  @IsInt() @Min(1) version!: number;
  @IsOptional() @IsIn(TYPES) type?: (typeof TYPES)[number];
  @IsOptional() @Transform(clean) @IsString() @Length(1, 4000) summary?: string;
  @IsOptional() @Transform(clean) @MaxLength(1000) outcome?: string | null;
  @IsOptional() @IsDateString() occurred_at?: string;
  @IsOptional() @IsUUID() contact_id?: string | null;
}

export class ListActivitiesQuery {
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(200) limit?: number;
  @IsOptional() @IsString() @MaxLength(400) cursor?: string;
  @IsOptional() @IsIn(TYPES) type?: (typeof TYPES)[number];
  @IsOptional() @IsUUID() customer_id?: string;
}

const SELECT = `ac.id, ac.customer_id, ac.contact_id, ac.type, ac.occurred_at, ac.summary, ac.outcome,
  ac.owner_membership_id, ac.created_at, ac.updated_at, ac.version, ac.archived_at`;

@Injectable()
export class ActivitiesService {
  constructor(private readonly db: DbService, private readonly audit: AuditService, private readonly idem: IdempotencyService) {}

  /** An activity is visible exactly when its customer is visible. */
  private async fetch(c: PoolClient, a: AuthContext, id: string) {
    const r = await c.query(
      `SELECT ${SELECT} FROM activities ac JOIN customers cu ON cu.id = ac.customer_id
        WHERE ac.id = $1 AND ($2::boolean OR cu.owner_membership_id = $3)`,
      [id, readsAllCustomers(a), a.membershipId],
    );
    return r.rows[0] as Record<string, unknown> | undefined;
  }

  private async assertContactBelongs(c: PoolClient, contactId: string, customerId: string) {
    const r = await c.query('SELECT 1 FROM contacts WHERE id = $1 AND customer_id = $2 AND archived_at IS NULL', [contactId, customerId]);
    if (!r.rows[0]) throw new BadRequestException('Contact does not belong to this customer');
  }

  create(a: AuthContext, customerId: string, dto: CreateActivityDto, idemKey: string | undefined, ip?: string) {
    return this.db.tx(txCtx(a), (c) =>
      this.idem.run(c, a, idemKey, `POST /customers/${customerId}/activities`, { dto }, async () => {
      await assertCustomerVisible(c, a, customerId, { activeOnly: true });
      if (dto.contact_id) await this.assertContactBelongs(c, dto.contact_id, customerId);
      const r = await c.query(
        `INSERT INTO activities (tenant_id, customer_id, contact_id, type, occurred_at, summary, outcome, owner_membership_id, created_by)
         VALUES ($1,$2,$3,$4,COALESCE($5::timestamptz, now()),$6,$7,$8,$9) RETURNING id`,
        [a.tenantId, customerId, dto.contact_id ?? null, dto.type, dto.occurred_at ?? null, dto.summary, dto.outcome ?? null, a.membershipId, a.userId],
      );
      const id = r.rows[0].id as string;
      await this.audit.record(c, {
        tenantId: a.tenantId, actorUserId: a.userId, action: 'activity.created', entityType: 'activity', entityId: id, ip,
        metadata: { type: dto.type },
      });
      return (await this.fetch(c, a, id))!;
      }),
    );
  }

  list(a: AuthContext, q: ListActivitiesQuery, customerId?: string) {
    const limit = clampLimit(q.limit);
    const cursor = decodeCursor(q.cursor);
    return this.db.tx(txCtx(a), async (c) => {
      if (customerId) await assertCustomerVisible(c, a, customerId);
      const params: unknown[] = [readsAllCustomers(a), a.membershipId];
      let where = 'WHERE ac.archived_at IS NULL AND ($1::boolean OR cu.owner_membership_id = $2)';
      const cust = customerId ?? q.customer_id;
      if (cust) { params.push(cust); where += ` AND ac.customer_id = $${params.length}`; }
      if (q.type) { params.push(q.type); where += ` AND ac.type = $${params.length}`; }
      where += keysetClause(cursor, params, 'ac.occurred_at', 'ac.id');
      params.push(limit + 1);
      const r = await c.query(
        `SELECT ${SELECT}, ${tsText('ac.occurred_at')} AS _cur_ts
           FROM activities ac JOIN customers cu ON cu.id = ac.customer_id ${where}
          ORDER BY ac.occurred_at DESC, ac.id DESC LIMIT $${params.length}`,
        params,
      );
      return toPage(r.rows as Array<{ id: string; _cur_ts: string }>, limit);
    });
  }

  get(a: AuthContext, id: string) {
    return this.db.tx(txCtx(a), async (c) => {
      const row = await this.fetch(c, a, id);
      if (!row) throw new NotFoundException('Activity not found');
      return row;
    });
  }

  /** The author edits their own entries; managers (company-wide visibility) may correct any visible one. */
  update(a: AuthContext, id: string, dto: UpdateActivityDto, ip?: string) {
    return this.db.tx(txCtx(a), async (c) => {
      const current = await this.fetch(c, a, id);
      if (!current) throw new NotFoundException('Activity not found');
      if (current.owner_membership_id !== a.membershipId && !readsAllCustomers(a)) throw new NotFoundException('Activity not found');
      if (dto.contact_id) await this.assertContactBelongs(c, dto.contact_id, current.customer_id as string);

      const u = new UpdateBuilder([id, dto.version]);
      if (dto.type !== undefined) u.set('type', dto.type);
      if (dto.summary !== undefined) u.set('summary', dto.summary);
      if (dto.outcome !== undefined) u.set('outcome', dto.outcome);
      if (dto.occurred_at !== undefined) u.set('occurred_at', dto.occurred_at);
      if (dto.contact_id !== undefined) u.set('contact_id', dto.contact_id);
      if (u.changed === 0) throw new BadRequestException('No fields to update');

      const r = await c.query(`UPDATE activities SET ${u.finish()} WHERE id = $1 AND version = $2 AND archived_at IS NULL RETURNING id`, u.params);
      if (!r.rows[0]) {
        const now = await this.fetch(c, a, id);
        throw new ConflictException({ message: now?.archived_at ? 'activity_archived' : 'version_conflict', current: now });
      }
      await this.audit.record(c, {
        tenantId: a.tenantId, actorUserId: a.userId, action: 'activity.updated', entityType: 'activity', entityId: id, ip,
        metadata: { fields_changed: u.changed },
      });
      return (await this.fetch(c, a, id))!;
    });
  }

  archive(a: AuthContext, id: string, ip?: string) {
    return this.db.tx(txCtx(a), async (c) => {
      const current = await this.fetch(c, a, id);
      if (!current || (current.owner_membership_id !== a.membershipId && !readsAllCustomers(a))) throw new NotFoundException('Activity not found');
      const r = await c.query('UPDATE activities SET archived_at = now(), updated_at = now(), version = version + 1 WHERE id = $1 AND archived_at IS NULL RETURNING id', [id]);
      if (!r.rows[0]) throw new NotFoundException('Activity not found');
      await this.audit.record(c, { tenantId: a.tenantId, actorUserId: a.userId, action: 'activity.archived', entityType: 'activity', entityId: id, ip });
      return (await this.fetch(c, a, id))!;
    });
  }
}

@ApiTags('activities')
@ApiBearerAuth()
@Controller()
export class ActivitiesController {
  constructor(private readonly svc: ActivitiesService) {}

  @RequirePermissions('activities.write') @Post('customers/:customerId/activities')
  create(@Auth() a: AuthContext, @Param('customerId', ParseUUIDPipe) customerId: string, @Body() dto: CreateActivityDto, @Headers('idempotency-key') idem?: string, @ClientIp() ip?: string) {
    return this.svc.create(a, customerId, dto, idem, ip);
  }

  @RequirePermissions('activities.read') @Get('customers/:customerId/activities')
  listForCustomer(@Auth() a: AuthContext, @Param('customerId', ParseUUIDPipe) customerId: string, @Query() q: ListActivitiesQuery) {
    return this.svc.list(a, q, customerId);
  }

  @RequirePermissions('activities.read') @Get('activities')
  list(@Auth() a: AuthContext, @Query() q: ListActivitiesQuery) {
    return this.svc.list(a, q);
  }

  @RequirePermissions('activities.read') @Get('activities/:id')
  get(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.svc.get(a, id);
  }

  @RequirePermissions('activities.write') @Patch('activities/:id')
  update(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string, @Body() dto: UpdateActivityDto, @ClientIp() ip?: string) {
    return this.svc.update(a, id, dto, ip);
  }

  @RequirePermissions('activities.write') @HttpCode(200) @Post('activities/:id/archive')
  archive(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string, @ClientIp() ip?: string) {
    return this.svc.archive(a, id, ip);
  }
}

@Module({ controllers: [ActivitiesController], providers: [ActivitiesService] })
export class ActivitiesModule {}

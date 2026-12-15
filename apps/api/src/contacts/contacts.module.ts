import {
  BadRequestException, Body, ConflictException, Controller, Get, HttpCode, Injectable, Module, NotFoundException,
  Headers, Param, ParseUUIDPipe, Patch, Post,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import { Transform } from 'class-transformer';
import { IsBoolean, IsInt, IsOptional, IsString, Length, Matches, MaxLength, Min } from 'class-validator';
import type { PoolClient } from 'pg';
import { AuditService } from '../audit/audit.service';
import type { AuthContext } from '../auth/auth.types';
import { Auth, ClientIp, RequirePermissions } from '../auth/decorators';
import { assertCustomerVisible, readsAllCustomers, txCtx } from '../common/access';
import { IdempotencyService } from '../common/idempotency';
import { UpdateBuilder } from '../common/sql';
import { DbService } from '../db/db.service';

const clean = ({ value }: { value: unknown }) => {
  if (typeof value !== 'string') return value;
  const t = value.trim();
  return t === '' ? null : t;
};

export class ContactFieldsDto {
  @IsOptional() @Transform(clean) @MaxLength(120) job_title?: string | null;
  @IsOptional() @Transform(clean) @Matches(/^[+()\-.\s0-9]{3,40}$/, { message: 'phone must be 3-40 digits/symbols' }) phone?: string | null;
  @IsOptional() @Transform(clean) @Length(3, 320) @Matches(/^[^\s@]+@[^\s@]+\.[^\s@]+$/, { message: 'email must be a valid address' }) email?: string | null;
  @IsOptional() @IsBoolean() is_primary?: boolean;
  @IsOptional() @Transform(clean) @MaxLength(5000) notes?: string | null;
}

export class CreateContactDto extends ContactFieldsDto {
  @Transform(clean) @IsString() @Length(1, 200) full_name!: string;
}

export class UpdateContactDto extends ContactFieldsDto {
  @IsInt() @Min(1) version!: number;
  @IsOptional() @Transform(clean) @IsString() @Length(1, 200) full_name?: string;
}

const SELECT = `ct.id, ct.customer_id, ct.full_name, ct.job_title, ct.phone, ct.email, ct.is_primary, ct.notes,
  ct.created_at, ct.updated_at, ct.version, ct.archived_at`;
const FIELDS = ['job_title', 'phone', 'email', 'is_primary', 'notes'] as const;

@Injectable()
export class ContactsService {
  constructor(private readonly db: DbService, private readonly audit: AuditService, private readonly idem: IdempotencyService) {}

  /** A contact is visible exactly when its customer is visible. */
  private async fetch(c: PoolClient, a: AuthContext, id: string) {
    const r = await c.query(
      `SELECT ${SELECT} FROM contacts ct JOIN customers cu ON cu.id = ct.customer_id
        WHERE ct.id = $1 AND ($2::boolean OR cu.owner_membership_id = $3)`,
      [id, readsAllCustomers(a), a.membershipId],
    );
    return r.rows[0] as Record<string, unknown> | undefined;
  }

  create(a: AuthContext, customerId: string, dto: CreateContactDto, idemKey: string | undefined, ip?: string) {
    return this.db.tx(txCtx(a), (c) =>
      this.idem.run(c, a, idemKey, `POST /customers/${customerId}/contacts`, { dto }, async () => {
      await assertCustomerVisible(c, a, customerId, { activeOnly: true });
      if (dto.is_primary) {
        await c.query('UPDATE contacts SET is_primary = false, updated_at = now(), version = version + 1 WHERE customer_id = $1 AND is_primary AND archived_at IS NULL', [customerId]);
      }
      const r = await c.query(
        `INSERT INTO contacts (tenant_id, customer_id, full_name, job_title, phone, email, is_primary, notes, created_by)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9) RETURNING id`,
        [a.tenantId, customerId, dto.full_name, dto.job_title ?? null, dto.phone ?? null, dto.email ?? null, dto.is_primary ?? false, dto.notes ?? null, a.userId],
      );
      const id = r.rows[0].id as string;
      await this.audit.record(c, { tenantId: a.tenantId, actorUserId: a.userId, action: 'contact.created', entityType: 'contact', entityId: id, ip });
      return (await this.fetch(c, a, id))!;
      }),
    );
  }

  listForCustomer(a: AuthContext, customerId: string) {
    return this.db.tx(txCtx(a), async (c) => {
      await assertCustomerVisible(c, a, customerId);
      const r = await c.query(
        `SELECT ${SELECT} FROM contacts ct WHERE ct.customer_id = $1 AND ct.archived_at IS NULL
          ORDER BY ct.is_primary DESC, ct.created_at DESC, ct.id DESC LIMIT 200`,
        [customerId],
      );
      return { items: r.rows };
    });
  }

  get(a: AuthContext, id: string) {
    return this.db.tx(txCtx(a), async (c) => {
      const row = await this.fetch(c, a, id);
      if (!row) throw new NotFoundException('Contact not found');
      return row;
    });
  }

  update(a: AuthContext, id: string, dto: UpdateContactDto, ip?: string) {
    return this.db.tx(txCtx(a), async (c) => {
      const current = await this.fetch(c, a, id);
      if (!current) throw new NotFoundException('Contact not found');

      const u = new UpdateBuilder([id, dto.version]);
      if (dto.full_name !== undefined) u.set('full_name', dto.full_name);
      for (const f of FIELDS) if (dto[f] !== undefined) u.set(f, dto[f]);
      if (u.changed === 0) throw new BadRequestException('No fields to update');

      if (dto.is_primary === true) {
        await c.query(
          'UPDATE contacts SET is_primary = false, updated_at = now(), version = version + 1 WHERE customer_id = $1 AND id <> $2 AND is_primary AND archived_at IS NULL',
          [current.customer_id, id],
        );
      }
      const r = await c.query(`UPDATE contacts SET ${u.finish()} WHERE id = $1 AND version = $2 AND archived_at IS NULL RETURNING id`, u.params);
      if (!r.rows[0]) {
        const now = await this.fetch(c, a, id);
        throw new ConflictException({ message: now?.archived_at ? 'contact_archived' : 'version_conflict', current: now });
      }
      await this.audit.record(c, {
        tenantId: a.tenantId, actorUserId: a.userId, action: 'contact.updated', entityType: 'contact', entityId: id, ip,
        metadata: { fields_changed: u.changed },
      });
      return (await this.fetch(c, a, id))!;
    });
  }

  archive(a: AuthContext, id: string, ip?: string) {
    return this.db.tx(txCtx(a), async (c) => {
      if (!(await this.fetch(c, a, id))) throw new NotFoundException('Contact not found');
      const r = await c.query(
        'UPDATE contacts SET archived_at = now(), is_primary = false, updated_at = now(), version = version + 1 WHERE id = $1 AND archived_at IS NULL RETURNING id',
        [id],
      );
      if (!r.rows[0]) throw new NotFoundException('Contact not found');
      await this.audit.record(c, { tenantId: a.tenantId, actorUserId: a.userId, action: 'contact.archived', entityType: 'contact', entityId: id, ip });
      return (await this.fetch(c, a, id))!;
    });
  }
}

@ApiTags('contacts')
@ApiBearerAuth()
@Controller()
export class ContactsController {
  constructor(private readonly svc: ContactsService) {}

  @RequirePermissions('contacts.write') @Post('customers/:customerId/contacts')
  create(@Auth() a: AuthContext, @Param('customerId', ParseUUIDPipe) customerId: string, @Body() dto: CreateContactDto, @Headers('idempotency-key') idem?: string, @ClientIp() ip?: string) {
    return this.svc.create(a, customerId, dto, idem, ip);
  }

  @RequirePermissions('contacts.read') @Get('customers/:customerId/contacts')
  list(@Auth() a: AuthContext, @Param('customerId', ParseUUIDPipe) customerId: string) {
    return this.svc.listForCustomer(a, customerId);
  }

  @RequirePermissions('contacts.read') @Get('contacts/:id')
  get(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.svc.get(a, id);
  }

  @RequirePermissions('contacts.write') @Patch('contacts/:id')
  update(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string, @Body() dto: UpdateContactDto, @ClientIp() ip?: string) {
    return this.svc.update(a, id, dto, ip);
  }

  @RequirePermissions('contacts.write') @HttpCode(200) @Post('contacts/:id/archive')
  archive(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string, @ClientIp() ip?: string) {
    return this.svc.archive(a, id, ip);
  }
}

@Module({ controllers: [ContactsController], providers: [ContactsService] })
export class ContactsModule {}

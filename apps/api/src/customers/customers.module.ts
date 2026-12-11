import {
  BadRequestException, Body, ConflictException, Controller, Get, Headers, HttpCode, Injectable, Module, NotFoundException,
  Param, ParseUUIDPipe, Patch, Post, Query,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import { Transform, Type } from 'class-transformer';
import {
  ArrayMaxSize, IsArray, IsIn, IsInt, IsNumber, IsOptional, IsString, IsUUID, IsUrl, Length, Matches, Max, MaxLength, Min,
} from 'class-validator';
import type { PoolClient } from 'pg';
import { AuditService } from '../audit/audit.service';
import type { AuthContext } from '../auth/auth.types';
import { Auth, ClientIp, RequirePermissions } from '../auth/decorators';
import { has, readsAllCustomers, txCtx } from '../common/access';
import { IdempotencyService } from '../common/idempotency';
import { escapeLike, normName, normPhone, websiteDomain } from '../common/normalize';
import { clampLimit, decodeCursor, keysetClause, toPage, tsText } from '../common/pagination';
import { DbService } from '../db/db.service';

const STATUSES = ['lead', 'active', 'inactive'] as const;

/** Trim strings; an empty string becomes null (clears an optional field). */
const clean = ({ value }: { value: unknown }) => {
  if (typeof value !== 'string') return value;
  const t = value.trim();
  return t === '' ? null : t;
};
const cleanUpper = ({ value }: { value: unknown }) => {
  const v = clean({ value });
  return typeof v === 'string' ? v.toUpperCase() : v;
};
const cleanTags = ({ value }: { value: unknown }) =>
  Array.isArray(value)
    ? [...new Set(value.map((t) => (typeof t === 'string' ? t.trim().toLowerCase() : t)))]
    : value;

/** Fields shared by create and update. Everything optional; null clears. */
export class CustomerFieldsDto {
  @IsOptional() @Transform(clean) @Matches(/^[+()\-.\s0-9]{3,40}$/, { message: 'phone must be 3-40 digits/symbols' }) phone?: string | null;
  @IsOptional() @Transform(clean) @Length(3, 320) @Matches(/^[^\s@]+@[^\s@]+\.[^\s@]+$/, { message: 'email must be a valid address' }) email?: string | null;
  @IsOptional() @Transform(clean) @MaxLength(300) @IsUrl({ protocols: ['http', 'https'], require_protocol: false }) website?: string | null;
  @IsOptional() @Transform(clean) @MaxLength(300) address_line?: string | null;
  @IsOptional() @Transform(clean) @MaxLength(120) city?: string | null;
  @IsOptional() @Transform(cleanUpper) @Matches(/^[A-Z]{2}$/, { message: 'country must be a 2-letter ISO code' }) country?: string | null;
  @IsOptional() @IsNumber() @Min(-90) @Max(90) latitude?: number | null;
  @IsOptional() @IsNumber() @Min(-180) @Max(180) longitude?: number | null;
  @IsOptional() @Transform(clean) @MaxLength(80) category?: string | null;
  @IsOptional() @IsIn(STATUSES) status?: (typeof STATUSES)[number];
  @IsOptional() @Transform(clean) @MaxLength(80) source?: string | null;
  @IsOptional() @Transform(clean) @MaxLength(10000) notes?: string | null;
  @IsOptional() @Transform(cleanTags) @IsArray() @ArrayMaxSize(20) @IsString({ each: true }) @Length(1, 50, { each: true }) tags?: string[];
}

export class CreateCustomerDto extends CustomerFieldsDto {
  @Transform(clean) @IsString() @Length(1, 300) name!: string;
}

export class UpdateCustomerDto extends CustomerFieldsDto {
  @IsInt() @Min(1) version!: number;
  @IsOptional() @Transform(clean) @IsString() @Length(1, 300) name?: string;
}

export class AssignCustomerDto {
  @IsUUID() owner_membership_id!: string;
}

export class ListCustomersQuery {
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(200) limit?: number;
  @IsOptional() @IsString() @MaxLength(400) cursor?: string;
  @IsOptional() @IsIn(STATUSES) status?: (typeof STATUSES)[number];
  @IsOptional() @IsString() @MaxLength(80) category?: string;
  @IsOptional() @IsUUID() owner?: string;
  @IsOptional() @Transform(({ value }) => (typeof value === 'string' ? value.trim().toLowerCase() : value)) @IsString() @MaxLength(50) tag?: string;
  @IsOptional() @IsString() @MaxLength(120) city?: string;
  @IsOptional() @IsString() @Length(1, 100) q?: string;
  @IsOptional() @Transform(({ value }) => value === 'true' || value === true) include_archived?: boolean;
}

const SELECT = `c.id, c.name, c.owner_membership_id, c.created_at, c.updated_at, c.version, c.archived_at,
  c.phone, c.email, c.website, c.address_line, c.city, c.country, c.category, c.status, c.source, c.notes,
  ST_Y(c.location::geometry) AS latitude, ST_X(c.location::geometry) AS longitude,
  COALESCE((SELECT array_agg(t.tag ORDER BY t.tag) FROM customer_tags t WHERE t.customer_id = c.id), '{}'::text[]) AS tags`;

const TEXT_FIELDS = ['phone', 'email', 'website', 'address_line', 'city', 'country', 'category', 'source', 'notes'] as const;

export interface DuplicateHit {
  id: string | null;
  name: string | null;
  reasons: string[];
  hidden: boolean;
}

/**
 * Finds existing, non-archived customers that look like the candidate. Reasons: same normalised phone,
 * same email, same website domain, or a similar name (>= 0.8 anywhere, >= 0.6 in the same city).
 * Reps that cannot see a match's owner only learn THAT a match exists (hidden), not who or what.
 */
export async function findCustomerDuplicates(
  c: PoolClient, a: AuthContext,
  cand: { name: string; phone?: string | null; email?: string | null; website?: string | null; city?: string | null },
  excludeId?: string,
): Promise<DuplicateHit[]> {
  const r = await c.query(
    `WITH hits AS (
       SELECT id, name, owner_membership_id,
         array_remove(ARRAY[
           CASE WHEN $1::text IS NOT NULL AND normalized_phone = $1::text THEN 'phone' END,
           CASE WHEN $2::citext IS NOT NULL AND email = $2::citext THEN 'email' END,
           CASE WHEN $3::text IS NOT NULL
                 AND split_part(regexp_replace(lower(website), '^(https?://)?(www\\.)?', ''), '/', 1) = $3::text THEN 'website' END,
           CASE WHEN similarity(normalized_name, $4::text) >= 0.8
                  OR (similarity(normalized_name, $4::text) >= 0.6 AND $5::text IS NOT NULL AND lower(city) = $5::text) THEN 'name' END
         ], NULL) AS reasons
       FROM customers
       WHERE archived_at IS NULL
         AND ($6::uuid IS NULL OR id <> $6::uuid)
         AND (   ($1::text IS NOT NULL AND normalized_phone = $1::text)
              OR ($2::citext IS NOT NULL AND email = $2::citext)
              OR normalized_name % $4::text
              OR ($3::text IS NOT NULL AND website IS NOT NULL))
     )
     SELECT id, name, owner_membership_id, reasons FROM hits WHERE cardinality(reasons) > 0 LIMIT 5`,
    [
      normPhone(cand.phone), cand.email ?? null, websiteDomain(cand.website), normName(cand.name),
      cand.city ? cand.city.toLowerCase() : null, excludeId ?? null,
    ],
  );
  const all = readsAllCustomers(a);
  return r.rows.map((row) => {
    const visible = all || row.owner_membership_id === a.membershipId;
    return { id: visible ? row.id : null, name: visible ? row.name : null, reasons: row.reasons as string[], hidden: !visible };
  });
}

/** Inserts one customer (owned by the caller) with location and tags; returns its id. Caller handles audit. */
export async function insertCustomerRow(c: PoolClient, a: AuthContext, dto: CreateCustomerDto): Promise<string> {
  const cols = ['tenant_id', 'name', 'owner_membership_id', 'created_by'];
  const params: unknown[] = [a.tenantId, dto.name, a.membershipId, a.userId];
  const exprs = ['$1', '$2', '$3', '$4'];
  for (const f of TEXT_FIELDS) {
    const v = dto[f];
    if (v !== undefined && v !== null) { params.push(v); cols.push(f); exprs.push(`$${params.length}`); }
  }
  if (dto.status !== undefined) { params.push(dto.status); cols.push('status'); exprs.push(`$${params.length}`); }
  if (dto.latitude != null && dto.longitude != null) {
    params.push(dto.longitude, dto.latitude);
    cols.push('location');
    exprs.push(`ST_SetSRID(ST_MakePoint($${params.length - 1}, $${params.length}), 4326)::geography`);
  }
  const ins = await c.query(`INSERT INTO customers (${cols.join(', ')}) VALUES (${exprs.join(', ')}) RETURNING id`, params);
  const id = ins.rows[0].id as string;
  if (dto.tags?.length) {
    await c.query('INSERT INTO customer_tags (tenant_id, customer_id, tag) SELECT $1, $2, unnest($3::text[])', [a.tenantId, id, dto.tags]);
  }
  return id;
}

@Injectable()
export class CustomersService {
  constructor(private readonly db: DbService, private readonly audit: AuditService, private readonly idem: IdempotencyService) {}

  private async fetch(c: PoolClient, a: AuthContext, id: string) {
    const r = await c.query(
      `SELECT ${SELECT} FROM customers c WHERE c.id = $1 AND ($2::boolean OR c.owner_membership_id = $3)`,
      [id, readsAllCustomers(a), a.membershipId],
    );
    return r.rows[0] as Record<string, unknown> | undefined;
  }

  private checkPoint(dto: { latitude?: number | null; longitude?: number | null }): void {
    const lat = dto.latitude, lng = dto.longitude;
    if ((lat === undefined) !== (lng === undefined) || (lat === null) !== (lng === null)) {
      throw new BadRequestException('latitude and longitude must be provided together');
    }
  }

  create(a: AuthContext, dto: CreateCustomerDto, force: boolean, idemKey: string | undefined, ip?: string) {
    return this.db.tx(txCtx(a), (c) =>
      this.idem.run(c, a, idemKey, 'POST /customers', { dto, force }, async () => {
        this.checkPoint(dto);
        const dups = await findCustomerDuplicates(c, a, dto);
        if (dups.length > 0 && !force) {
          throw new ConflictException({ message: 'possible_duplicates', duplicates: dups });
        }

        const id = await insertCustomerRow(c, a, dto);
        await this.audit.record(c, {
          tenantId: a.tenantId, actorUserId: a.userId, action: 'customer.created', entityType: 'customer', entityId: id, ip,
          metadata: dups.length > 0 ? { forced_despite_duplicates: true } : {},
        });
        return (await this.fetch(c, a, id))!;
      }),
    );
  }

  list(a: AuthContext, q: ListCustomersQuery) {
    const limit = clampLimit(q.limit);
    const cursor = decodeCursor(q.cursor);
    return this.db.tx(txCtx(a), async (c) => {
      const params: unknown[] = [readsAllCustomers(a), a.membershipId];
      let where = 'WHERE ($1::boolean OR c.owner_membership_id = $2)';
      if (!q.include_archived) where += ' AND c.archived_at IS NULL';
      const add = (sql: string, v: unknown) => { params.push(v); where += ` AND ${sql.replace('?', `$${params.length}`)}`; };
      if (q.status) add('c.status = ?', q.status);
      if (q.category) add('c.category = ?', q.category);
      if (q.owner) add('c.owner_membership_id = ?', q.owner);
      if (q.city) add('lower(c.city) = lower(?)', q.city);
      if (q.tag) add('EXISTS (SELECT 1 FROM customer_tags t WHERE t.customer_id = c.id AND t.tag = ?)', q.tag);
      if (q.q) {
        const like = `%${escapeLike(q.q.toLowerCase())}%`;
        const digits = normPhone(q.q);
        params.push(like);
        let cond = `c.normalized_name LIKE $${params.length} OR lower(coalesce(c.city, '')) LIKE $${params.length} OR lower(coalesce(c.email::text, '')) LIKE $${params.length}`;
        if (digits) { params.push(`${digits}%`); cond += ` OR c.normalized_phone LIKE $${params.length}`; }
        where += ` AND (${cond})`;
      }
      where += keysetClause(cursor, params, 'c.created_at', 'c.id');
      params.push(limit + 1);
      const r = await c.query(
        `SELECT ${SELECT}, ${tsText('c.created_at')} AS _cur_ts FROM customers c ${where}
          ORDER BY c.created_at DESC, c.id DESC LIMIT $${params.length}`,
        params,
      );
      return toPage(r.rows as Array<{ id: string; _cur_ts: string }>, limit);
    });
  }

  get(a: AuthContext, id: string) {
    return this.db.tx(txCtx(a), async (c) => {
      const row = await this.fetch(c, a, id);
      if (!row) throw new NotFoundException('Customer not found'); // same answer for "other tenant", "other rep" and "does not exist"
      return row;
    });
  }

  update(a: AuthContext, id: string, dto: UpdateCustomerDto, ip?: string) {
    return this.db.tx(txCtx(a), async (c) => {
      this.checkPoint(dto);
      const params: unknown[] = [id, dto.version, readsAllCustomers(a), a.membershipId];
      const sets: string[] = [];
      let changed = 0;
      if (dto.name !== undefined) { params.push(dto.name); sets.push(`name = $${params.length}`); changed++; }
      for (const f of TEXT_FIELDS) {
        if (dto[f] !== undefined) { params.push(dto[f]); sets.push(`${f} = $${params.length}`); changed++; }
      }
      if (dto.status !== undefined) { params.push(dto.status); sets.push(`status = $${params.length}`); changed++; }
      if (dto.latitude !== undefined) {
        changed++;
        if (dto.latitude === null) sets.push('location = NULL');
        else {
          params.push(dto.longitude, dto.latitude);
          sets.push(`location = ST_SetSRID(ST_MakePoint($${params.length - 1}, $${params.length}), 4326)::geography`);
        }
      }
      if (dto.tags !== undefined) changed++;
      if (changed === 0) throw new BadRequestException('No fields to update');

      sets.push('updated_at = now()', 'version = version + 1');
      const r = await c.query(
        `UPDATE customers SET ${sets.join(', ')}
          WHERE id = $1 AND version = $2 AND archived_at IS NULL AND ($3::boolean OR owner_membership_id = $4)
          RETURNING id`,
        params,
      );
      if (!r.rows[0]) {
        const current = await this.fetch(c, a, id);
        if (!current) throw new NotFoundException('Customer not found');
        if (current.archived_at) throw new ConflictException({ message: 'customer_archived', current });
        throw new ConflictException({ message: 'version_conflict', current });
      }
      if (dto.tags !== undefined) {
        await c.query('DELETE FROM customer_tags WHERE customer_id = $1', [id]);
        if (dto.tags.length) {
          await c.query('INSERT INTO customer_tags (tenant_id, customer_id, tag) SELECT $1, $2, unnest($3::text[])', [a.tenantId, id, dto.tags]);
        }
      }
      await this.audit.record(c, {
        tenantId: a.tenantId, actorUserId: a.userId, action: 'customer.updated', entityType: 'customer', entityId: id, ip,
        metadata: { fields_changed: changed },
      });
      return (await this.fetch(c, a, id))!;
    });
  }

  private setArchived(a: AuthContext, id: string, archive: boolean, ip?: string) {
    return this.db.tx(txCtx(a), async (c) => {
      const r = await c.query(
        `UPDATE customers SET archived_at = ${archive ? 'now()' : 'NULL'}, updated_at = now(), version = version + 1
          WHERE id = $1 AND (archived_at IS NULL) = $2::boolean RETURNING id`,
        [id, archive],
      );
      if (!r.rows[0]) throw new NotFoundException('Customer not found');
      await this.audit.record(c, {
        tenantId: a.tenantId, actorUserId: a.userId, action: archive ? 'customer.archived' : 'customer.restored',
        entityType: 'customer', entityId: id, ip,
      });
      return (await this.fetch(c, a, id))!;
    });
  }

  archive(a: AuthContext, id: string, ip?: string) { return this.setArchived(a, id, true, ip); }
  restore(a: AuthContext, id: string, ip?: string) { return this.setArchived(a, id, false, ip); }

  assign(a: AuthContext, id: string, dto: AssignCustomerDto, ip?: string) {
    return this.db.tx(txCtx(a), async (c) => {
      const m = await c.query("SELECT 1 FROM memberships WHERE id = $1 AND status = 'active'", [dto.owner_membership_id]);
      if (!m.rows[0]) throw new BadRequestException('Target employee not found or not active');
      const r = await c.query(
        `UPDATE customers SET owner_membership_id = $2, updated_at = now(), version = version + 1
          WHERE id = $1 AND archived_at IS NULL RETURNING id`,
        [id, dto.owner_membership_id],
      );
      if (!r.rows[0]) throw new NotFoundException('Customer not found');
      await this.audit.record(c, {
        tenantId: a.tenantId, actorUserId: a.userId, action: 'customer.assigned', entityType: 'customer', entityId: id, ip,
        metadata: { to_membership_id: dto.owner_membership_id },
      });
      return (await this.fetch(c, a, id))!;
    });
  }
}

@ApiTags('customers')
@ApiBearerAuth()
@Controller('customers')
export class CustomersController {
  constructor(private readonly svc: CustomersService) {}

  @RequirePermissions('customers.write') @Post()
  create(
    @Auth() a: AuthContext, @Body() dto: CreateCustomerDto, @Query('force') force?: string,
    @Headers('idempotency-key') idem?: string, @ClientIp() ip?: string,
  ) {
    return this.svc.create(a, dto, force === 'true', idem, ip);
  }

  @RequirePermissions('customers.read') @Get()
  list(@Auth() a: AuthContext, @Query() q: ListCustomersQuery) {
    return this.svc.list(a, q);
  }

  @RequirePermissions('customers.read') @Get(':id')
  get(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.svc.get(a, id);
  }

  @RequirePermissions('customers.write') @Patch(':id')
  update(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string, @Body() dto: UpdateCustomerDto, @ClientIp() ip?: string) {
    return this.svc.update(a, id, dto, ip);
  }

  @RequirePermissions('customers.archive') @HttpCode(200) @Post(':id/archive')
  archive(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string, @ClientIp() ip?: string) {
    return this.svc.archive(a, id, ip);
  }

  @RequirePermissions('customers.archive') @HttpCode(200) @Post(':id/restore')
  restore(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string, @ClientIp() ip?: string) {
    return this.svc.restore(a, id, ip);
  }

  /** Reassigning ownership moves a customer between reps, so it needs company-wide visibility. */
  @RequirePermissions('customers.read_all', 'customers.write') @HttpCode(200) @Post(':id/assign')
  assign(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string, @Body() dto: AssignCustomerDto, @ClientIp() ip?: string) {
    return this.svc.assign(a, id, dto, ip);
  }
}

@Module({ controllers: [CustomersController], providers: [CustomersService], exports: [CustomersService] })
export class CustomersModule {}

// Kept for callers that check a single permission directly.
export const canExport = (a: AuthContext): boolean => has(a, 'customers.export');

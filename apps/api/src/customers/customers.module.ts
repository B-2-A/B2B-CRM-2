import { Body, Controller, Get, HttpCode, Injectable, Module, NotFoundException, Param, ParseUUIDPipe, Post } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import { Transform } from 'class-transformer';
import { IsString, Length } from 'class-validator';
import { AuditService } from '../audit/audit.service';
import type { AuthContext } from '../auth/auth.types';
import { Auth, ClientIp, RequirePermissions } from '../auth/decorators';
import { DbService } from '../db/db.service';

export class CreateCustomerDto {
  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value)) @IsString() @Length(1, 300) name!: string;
}

const COLUMNS = 'id, name, owner_membership_id, created_at, updated_at, version, archived_at';

@Injectable()
export class CustomersService {
  constructor(private readonly db: DbService, private readonly audit: AuditService) {}

  private ctx(a: AuthContext) {
    return { tenantId: a.tenantId, userId: a.userId };
  }

  /** Reps (customers.read only) see their own customers; customers.read_all sees the whole company. */
  private canReadAll(a: AuthContext): boolean {
    return a.permissions.includes('customers.read_all');
  }

  create(a: AuthContext, dto: CreateCustomerDto, ip?: string) {
    return this.db.tx(this.ctx(a), async (c) => {
      const r = await c.query(
        `INSERT INTO customers (tenant_id, name, owner_membership_id, created_by)
         VALUES ($1,$2,$3,$4) RETURNING ${COLUMNS}`,
        [a.tenantId, dto.name, a.membershipId, a.userId],
      );
      await this.audit.record(c, { tenantId: a.tenantId, actorUserId: a.userId, action: 'customer.created', entityType: 'customer', entityId: r.rows[0].id, ip });
      return r.rows[0];
    });
  }

  list(a: AuthContext) {
    return this.db.tx(this.ctx(a), async (c) => {
      const r = await c.query(
        `SELECT ${COLUMNS} FROM customers
          WHERE archived_at IS NULL AND ($1::boolean OR owner_membership_id = $2)
          ORDER BY created_at DESC LIMIT 200`,
        [this.canReadAll(a), a.membershipId],
      );
      return r.rows;
    });
  }

  get(a: AuthContext, id: string) {
    return this.db.tx(this.ctx(a), async (c) => {
      const r = await c.query(
        `SELECT ${COLUMNS} FROM customers WHERE id = $1 AND ($2::boolean OR owner_membership_id = $3)`,
        [id, this.canReadAll(a), a.membershipId],
      );
      if (!r.rows[0]) throw new NotFoundException('Customer not found'); // same answer for "other tenant" and "does not exist"
      return r.rows[0];
    });
  }

  archive(a: AuthContext, id: string, ip?: string) {
    return this.db.tx(this.ctx(a), async (c) => {
      const r = await c.query(
        `UPDATE customers SET archived_at = now(), updated_at = now(), version = version + 1
          WHERE id = $1 AND archived_at IS NULL RETURNING ${COLUMNS}`,
        [id],
      );
      if (!r.rows[0]) throw new NotFoundException('Customer not found');
      await this.audit.record(c, { tenantId: a.tenantId, actorUserId: a.userId, action: 'customer.archived', entityType: 'customer', entityId: id, ip });
      return r.rows[0];
    });
  }
}

@ApiTags('customers')
@ApiBearerAuth()
@Controller('customers')
export class CustomersController {
  constructor(private readonly svc: CustomersService) {}

  @RequirePermissions('customers.write') @Post()
  create(@Auth() a: AuthContext, @Body() dto: CreateCustomerDto, @ClientIp() ip?: string) {
    return this.svc.create(a, dto, ip);
  }

  @RequirePermissions('customers.read') @Get()
  list(@Auth() a: AuthContext) {
    return this.svc.list(a);
  }

  @RequirePermissions('customers.read') @Get(':id')
  get(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.svc.get(a, id);
  }

  @RequirePermissions('customers.archive') @HttpCode(200) @Post(':id/archive')
  archive(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string, @ClientIp() ip?: string) {
    return this.svc.archive(a, id, ip);
  }
}

@Module({ controllers: [CustomersController], providers: [CustomersService] })
export class CustomersModule {}

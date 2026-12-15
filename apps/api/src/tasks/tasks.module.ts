import {
  BadRequestException, Body, ConflictException, Controller, ForbiddenException, Get, HttpCode, Injectable, Module,
  Headers, NotFoundException, Param, ParseUUIDPipe, Patch, Post, Query,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import { Transform, Type } from 'class-transformer';
import { IsBoolean, IsDateString, IsIn, IsInt, IsOptional, IsString, IsUUID, Length, Max, MaxLength, Min } from 'class-validator';
import type { PoolClient } from 'pg';
import { AuditService } from '../audit/audit.service';
import type { AuthContext } from '../auth/auth.types';
import { Auth, ClientIp, RequirePermissions } from '../auth/decorators';
import { assertCustomerVisible, has, txCtx } from '../common/access';
import { IdempotencyService } from '../common/idempotency';
import { clampLimit, decodeCursor, keysetClause, toPage, tsText } from '../common/pagination';
import { UpdateBuilder } from '../common/sql';
import { DbService } from '../db/db.service';

const STATUSES = ['open', 'done', 'cancelled'] as const;
const clean = ({ value }: { value: unknown }) => {
  if (typeof value !== 'string') return value;
  const t = value.trim();
  return t === '' ? null : t;
};
const bool = ({ value }: { value: unknown }) => value === 'true' || value === true;

export class CreateTaskDto {
  @Transform(clean) @IsString() @Length(1, 300) title!: string;
  @IsOptional() @Transform(clean) @MaxLength(4000) details?: string | null;
  @IsOptional() @IsDateString() due_at?: string | null;
  @IsOptional() @IsUUID() customer_id?: string | null;
  @IsOptional() @IsUUID() contact_id?: string | null;
  @IsOptional() @IsUUID() assigned_membership_id?: string;
}

export class UpdateTaskDto {
  @IsInt() @Min(1) version!: number;
  @IsOptional() @Transform(clean) @IsString() @Length(1, 300) title?: string;
  @IsOptional() @Transform(clean) @MaxLength(4000) details?: string | null;
  @IsOptional() @IsDateString() due_at?: string | null;
  @IsOptional() @IsIn(STATUSES) status?: (typeof STATUSES)[number];
  @IsOptional() @IsUUID() assigned_membership_id?: string;
}

export class CompleteTaskDto {
  @IsInt() @Min(1) version!: number;
}

export class ListTasksQuery {
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(200) limit?: number;
  @IsOptional() @IsString() @MaxLength(400) cursor?: string;
  @IsOptional() @IsIn(STATUSES) status?: (typeof STATUSES)[number];
  @IsOptional() @IsUUID() assignee?: string;
  @IsOptional() @IsUUID() customer_id?: string;
  @IsOptional() @Transform(bool) @IsBoolean() overdue?: boolean;
  @IsOptional() @IsDateString() due_before?: string;
}

const SELECT = `t.id, t.customer_id, t.contact_id, t.assigned_membership_id, t.title, t.details, t.due_at, t.status,
  t.completed_at, t.created_at, t.updated_at, t.version`;

@Injectable()
export class TasksService {
  constructor(private readonly db: DbService, private readonly audit: AuditService, private readonly idem: IdempotencyService) {}

  /** tasks.read_all sees every task; others see tasks assigned to them or created by them. */
  private visible(a: AuthContext) {
    return { sql: '($1::boolean OR t.assigned_membership_id = $2 OR t.created_by = $3)', params: [has(a, 'tasks.read_all'), a.membershipId, a.userId] };
  }

  private async fetch(c: PoolClient, a: AuthContext, id: string) {
    const v = this.visible(a);
    const r = await c.query(`SELECT ${SELECT} FROM tasks t WHERE t.id = $4 AND ${v.sql}`, [...v.params, id]);
    return r.rows[0] as Record<string, unknown> | undefined;
  }

  private async assertAssignable(c: PoolClient, a: AuthContext, membershipId: string) {
    if (membershipId !== a.membershipId && !has(a, 'tasks.read_all')) {
      throw new ForbiddenException('You can only assign tasks to yourself');
    }
    const m = await c.query("SELECT 1 FROM memberships WHERE id = $1 AND status = 'active'", [membershipId]);
    if (!m.rows[0]) throw new BadRequestException('Assignee not found or not active');
  }

  create(a: AuthContext, dto: CreateTaskDto, idemKey: string | undefined, ip?: string) {
    return this.db.tx(txCtx(a), (c) =>
      this.idem.run(c, a, idemKey, 'POST /tasks', { dto }, async () => {
      const assignee = dto.assigned_membership_id ?? a.membershipId;
      await this.assertAssignable(c, a, assignee);
      if (dto.customer_id) await assertCustomerVisible(c, a, dto.customer_id, { activeOnly: true });
      if (dto.contact_id) {
        if (!dto.customer_id) throw new BadRequestException('contact_id requires customer_id');
        const ct = await c.query('SELECT 1 FROM contacts WHERE id = $1 AND customer_id = $2 AND archived_at IS NULL', [dto.contact_id, dto.customer_id]);
        if (!ct.rows[0]) throw new BadRequestException('Contact does not belong to this customer');
      }
      const r = await c.query(
        `INSERT INTO tasks (tenant_id, customer_id, contact_id, assigned_membership_id, title, details, due_at, created_by)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8) RETURNING id`,
        [a.tenantId, dto.customer_id ?? null, dto.contact_id ?? null, assignee, dto.title, dto.details ?? null, dto.due_at ?? null, a.userId],
      );
      const id = r.rows[0].id as string;
      await this.audit.record(c, { tenantId: a.tenantId, actorUserId: a.userId, action: 'task.created', entityType: 'task', entityId: id, ip });
      return (await this.fetch(c, a, id))!;
      }),
    );
  }

  list(a: AuthContext, q: ListTasksQuery) {
    const limit = clampLimit(q.limit);
    const cursor = decodeCursor(q.cursor);
    return this.db.tx(txCtx(a), async (c) => {
      const v = this.visible(a);
      const params: unknown[] = [...v.params];
      let where = `WHERE ${v.sql}`;
      if (q.status) { params.push(q.status); where += ` AND t.status = $${params.length}`; }
      if (q.assignee) { params.push(q.assignee); where += ` AND t.assigned_membership_id = $${params.length}`; }
      if (q.customer_id) { params.push(q.customer_id); where += ` AND t.customer_id = $${params.length}`; }
      if (q.overdue) where += " AND t.status = 'open' AND t.due_at < now()";
      if (q.due_before) { params.push(q.due_before); where += ` AND t.due_at < $${params.length}::timestamptz`; }
      where += keysetClause(cursor, params, 't.created_at', 't.id');
      params.push(limit + 1);
      const r = await c.query(
        `SELECT ${SELECT}, ${tsText('t.created_at')} AS _cur_ts FROM tasks t ${where}
          ORDER BY t.created_at DESC, t.id DESC LIMIT $${params.length}`,
        params,
      );
      return toPage(r.rows as Array<{ id: string; _cur_ts: string }>, limit);
    });
  }

  get(a: AuthContext, id: string) {
    return this.db.tx(txCtx(a), async (c) => {
      const row = await this.fetch(c, a, id);
      if (!row) throw new NotFoundException('Task not found');
      return row;
    });
  }

  update(a: AuthContext, id: string, dto: UpdateTaskDto, ip?: string) {
    return this.db.tx(txCtx(a), async (c) => {
      if (!(await this.fetch(c, a, id))) throw new NotFoundException('Task not found');
      const u = new UpdateBuilder([id, dto.version]);
      if (dto.title !== undefined) u.set('title', dto.title);
      if (dto.details !== undefined) u.set('details', dto.details);
      if (dto.due_at !== undefined) u.set('due_at', dto.due_at);
      if (dto.assigned_membership_id !== undefined) {
        await this.assertAssignable(c, a, dto.assigned_membership_id);
        u.set('assigned_membership_id', dto.assigned_membership_id);
      }
      if (dto.status !== undefined) {
        u.set('status', dto.status);
        u.sets.push(dto.status === 'done' ? 'completed_at = now()' : 'completed_at = NULL');
      }
      if (u.changed === 0) throw new BadRequestException('No fields to update');

      const r = await c.query(`UPDATE tasks SET ${u.finish()} WHERE id = $1 AND version = $2 RETURNING id`, u.params);
      if (!r.rows[0]) throw new ConflictException({ message: 'version_conflict', current: await this.fetch(c, a, id) });
      await this.audit.record(c, {
        tenantId: a.tenantId, actorUserId: a.userId, action: 'task.updated', entityType: 'task', entityId: id, ip,
        metadata: { fields_changed: u.changed },
      });
      return (await this.fetch(c, a, id))!;
    });
  }

  complete(a: AuthContext, id: string, dto: CompleteTaskDto, ip?: string) {
    return this.db.tx(txCtx(a), async (c) => {
      if (!(await this.fetch(c, a, id))) throw new NotFoundException('Task not found');
      const r = await c.query(
        "UPDATE tasks SET status = 'done', completed_at = now(), updated_at = now(), version = version + 1 WHERE id = $1 AND version = $2 AND status = 'open' RETURNING id",
        [id, dto.version],
      );
      if (!r.rows[0]) throw new ConflictException({ message: 'version_conflict_or_not_open', current: await this.fetch(c, a, id) });
      await this.audit.record(c, { tenantId: a.tenantId, actorUserId: a.userId, action: 'task.completed', entityType: 'task', entityId: id, ip });
      return (await this.fetch(c, a, id))!;
    });
  }
}

@ApiTags('tasks')
@ApiBearerAuth()
@Controller('tasks')
export class TasksController {
  constructor(private readonly svc: TasksService) {}

  @RequirePermissions('tasks.write') @Post()
  create(@Auth() a: AuthContext, @Body() dto: CreateTaskDto, @Headers('idempotency-key') idem?: string, @ClientIp() ip?: string) {
    return this.svc.create(a, dto, idem, ip);
  }

  @RequirePermissions('tasks.read') @Get()
  list(@Auth() a: AuthContext, @Query() q: ListTasksQuery) {
    return this.svc.list(a, q);
  }

  @RequirePermissions('tasks.read') @Get(':id')
  get(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.svc.get(a, id);
  }

  @RequirePermissions('tasks.write') @Patch(':id')
  update(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string, @Body() dto: UpdateTaskDto, @ClientIp() ip?: string) {
    return this.svc.update(a, id, dto, ip);
  }

  @RequirePermissions('tasks.write') @HttpCode(200) @Post(':id/complete')
  complete(@Auth() a: AuthContext, @Param('id', ParseUUIDPipe) id: string, @Body() dto: CompleteTaskDto, @ClientIp() ip?: string) {
    return this.svc.complete(a, id, dto, ip);
  }
}

@Module({ controllers: [TasksController], providers: [TasksService] })
export class TasksModule {}

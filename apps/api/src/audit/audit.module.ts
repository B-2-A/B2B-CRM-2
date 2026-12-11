import { Controller, Get, Module, Query } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../auth/auth.types';
import { Auth, RequirePermissions } from '../auth/decorators';
import { DbService } from '../db/db.service';

@ApiTags('audit')
@ApiBearerAuth()
@Controller('audit')
export class AuditController {
  constructor(private readonly db: DbService) {}

  @RequirePermissions('audit.read') @Get()
  list(@Auth() a: AuthContext, @Query('limit') limit?: string) {
    const n = Math.min(Math.max(Number(limit) || 50, 1), 200);
    return this.db.tx({ tenantId: a.tenantId, userId: a.userId }, async (c) => {
      const r = await c.query(
        'SELECT seq, actor_user_id, action, entity_type, entity_id, metadata, created_at FROM audit_log ORDER BY seq DESC LIMIT $1',
        [n],
      );
      return r.rows;
    });
  }

  @RequirePermissions('audit.read') @Get('verify')
  verify(@Auth() a: AuthContext) {
    return this.db.tx({ tenantId: a.tenantId, userId: a.userId }, async (c) => ({
      valid: (await c.query('SELECT audit_verify_chain() AS ok')).rows[0].ok as boolean,
    }));
  }
}

@Module({ controllers: [AuditController] })
export class AuditModule {}

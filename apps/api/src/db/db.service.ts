import { Injectable, OnModuleDestroy } from '@nestjs/common';
import { Pool, PoolClient } from 'pg';
import { getConfig } from '../config/env';

export interface TxCtx {
  tenantId?: string;
  userId?: string;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * The ONLY door to the database. Every unit of work runs in a transaction whose tenant/user
 * context is set with transaction-local settings (SET LOCAL semantics), which the PostgreSQL
 * row-level-security policies read. The context must come from server-verified identity.
 */
@Injectable()
export class DbService implements OnModuleDestroy {
  private readonly pool: Pool;

  constructor() {
    const c = getConfig().pg;
    this.pool = new Pool({ host: c.host, port: c.port, database: c.database, user: c.user, password: c.password, max: 10 });
  }

  async tx<T>(ctx: TxCtx, fn: (client: PoolClient) => Promise<T>): Promise<T> {
    for (const v of [ctx.tenantId, ctx.userId]) {
      if (v !== undefined && !UUID.test(v)) throw new Error('Invalid database context');
    }
    const client = await this.pool.connect();
    try {
      await client.query('BEGIN');
      await client.query("SELECT set_config('app.tenant_id', $1, true), set_config('app.user_id', $2, true)", [
        ctx.tenantId ?? '',
        ctx.userId ?? '',
      ]);
      const result = await fn(client);
      await client.query('COMMIT');
      return result;
    } catch (e) {
      await client.query('ROLLBACK').catch(() => undefined);
      throw e;
    } finally {
      client.release();
    }
  }

  async onModuleDestroy(): Promise<void> {
    await this.pool.end();
  }
}

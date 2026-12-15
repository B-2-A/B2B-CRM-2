import { Injectable, Logger, OnModuleDestroy } from '@nestjs/common';
import { Pool, PoolClient } from 'pg';
import { getConfig } from '../config/env';

export interface TxCtx {
  tenantId?: string;
  userId?: string;
}

/**
 * True when the error shows the CONNECTION (not just the statement) is gone or unusable, so the client must be
 * discarded instead of returned to the pool. Evidence used, in order: the server reported a FATAL/PANIC
 * (it ends the session: transaction_timeout 25P04, idle_in_transaction_session_timeout 25P03, admin shutdown /
 * pg_terminate_backend 57P01, crash 57P02, startup 57P03), a connection-exception SQLSTATE (class 08), or the
 * driver's own "connection terminated / not queryable" errors. Ordinary SQL errors (constraint violation,
 * statement_timeout 57014, ...) leave the connection usable and are NOT matched.
 */
export function isConnectionFailure(e: unknown): boolean {
  const x = e as { code?: string; severity?: string; message?: string } | null | undefined;
  if (!x) return false;
  if (x.severity === 'FATAL' || x.severity === 'PANIC') return true;
  if (typeof x.code === 'string') {
    if (x.code.startsWith('08')) return true;
    if (['25P03', '25P04', '57P01', '57P02', '57P03', 'ECONNRESET', 'EPIPE', 'ETIMEDOUT'].includes(x.code)) return true;
  }
  return /connection terminated|not queryable|connection error|Connection ended/i.test(x.message ?? '');
}

const noop = (): void => undefined;
const hasCode = (e: unknown): boolean => typeof (e as { code?: unknown } | null | undefined)?.code === 'string';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * The ONLY door to the database. Every unit of work runs in a transaction whose tenant/user
 * context is set with transaction-local settings (SET LOCAL semantics), which the PostgreSQL
 * row-level-security policies read. The context must come from server-verified identity.
 */
@Injectable()
export class DbService implements OnModuleDestroy {
  private readonly pool: Pool;
  private readonly log = new Logger(DbService.name);

  constructor() {
    const c = getConfig().pg;
    this.pool = new Pool({
      host: c.host,
      port: c.port,
      database: c.database,
      user: c.user,
      password: c.password,
      max: 10,
      // Fail fast instead of hanging: a stuck query or an exhausted pool must not hold requests forever.
      connectionTimeoutMillis: 5_000,
      idleTimeoutMillis: 30_000,
      statement_timeout: 60_000,
      idle_in_transaction_session_timeout: 60_000,
    });
    // An error on an IDLE pooled client (for example the database restarted) is emitted on the pool. Without a
    // listener Node treats it as an uncaught exception and the process dies. The client is discarded by pg.
    this.pool.on('error', (e) => this.log.error(`idle database client error: ${e.message}`));
  }

  async tx<T>(ctx: TxCtx, fn: (client: PoolClient) => Promise<T>): Promise<T> {
    for (const v of [ctx.tenantId, ctx.userId]) {
      if (v !== undefined && !UUID.test(v)) throw new Error('Invalid database context');
    }
    const client = await this.pool.connect();
    // An asynchronous connection-level failure (the server terminated the session, the network dropped) is emitted
    // as an 'error' EVENT on the checked-out client, possibly while no query is running. Without a listener Node
    // treats it as an uncaught exception and ends the process. The listener lives for exactly this checkout (it is
    // removed in `finally`, so listeners never accumulate on a reused client) and records that the client is broken.
    let broken: unknown;
    const onClientError = (e: Error): void => {
      broken ??= e;
      this.log.warn(`database connection error during a transaction: ${e.message}`);
    };
    client.on('error', onClientError);
    try {
      await client.query('BEGIN');
      await client.query("SELECT set_config('app.tenant_id', $1, true), set_config('app.user_id', $2, true)", [
        ctx.tenantId ?? '',
        ctx.userId ?? '',
      ]);
      const result = await fn(client);
      if (broken) throw broken; // the connection died while the work was idle: do not try to COMMIT on it
      await client.query('COMMIT');
      return result; // committed: a connection error that arrives after this point does not undo it
    } catch (e) {
      if (broken === undefined && isConnectionFailure(e)) broken = e;
      // After the server ends a session that is idle, the failing call only reports the driver's generic "client is
      // not queryable"; the server's own FATAL (with its SQLSTATE) arrived earlier as the 'error' event. Report the
      // error that carries the SQLSTATE so callers (and the HTTP layer) can tell the causes apart.
      const reported = !hasCode(e) && hasCode(broken) ? broken : e;
      if (broken === undefined) {
        // A normal failure (SQL error, constraint, statement_timeout, thrown error): roll back on the live
        // connection. If even the rollback fails the connection state is unknown, so the client is discarded.
        await client.query('ROLLBACK').catch((re: unknown) => {
          broken = re;
        });
      }
      throw reported;
    } finally {
      client.removeListener('error', onClientError);
      if (broken !== undefined) {
        // Late events from a dying socket must not become uncaught exceptions either; the client is going away.
        client.on('error', noop);
        client.release(true); // destroy: the pool opens a fresh connection when it needs one
      } else {
        client.release(false);
      }
    }
  }

  async onModuleDestroy(): Promise<void> {
    await this.pool.end();
  }
}

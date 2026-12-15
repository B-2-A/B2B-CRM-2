import { Injectable, Logger, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { DbService } from './db.service';

export interface PurgeResult {
  refresh_tokens_deleted: number;
  idempotency_keys_deleted: number;
  import_staged_wiped: number;
  import_jobs_deleted: number;
}

/**
 * Housekeeping: removes data that is no longer needed (expired sessions, old idempotency keys, staged import
 * rows of expired previews). The work is done by the SECURITY DEFINER function purge_expired_data() because it
 * spans all tenants. Runs at start-up and then hourly; disabled when NODE_ENV=test or RETENTION_SWEEP=off.
 * With several API instances each runs it; the deletes are idempotent, so that is only redundant work.
 */
@Injectable()
export class RetentionService implements OnModuleInit, OnModuleDestroy {
  private readonly log = new Logger(RetentionService.name);
  private timer?: NodeJS.Timeout;

  constructor(private readonly db: DbService) {}

  onModuleInit(): void {
    if (process.env.NODE_ENV === 'test' || process.env.RETENTION_SWEEP === 'off') return;
    void this.safeRun();
    this.timer = setInterval(() => void this.safeRun(), 60 * 60 * 1000);
    this.timer.unref();
  }

  onModuleDestroy(): void {
    if (this.timer) clearInterval(this.timer);
  }

  async run(): Promise<PurgeResult> {
    const r = await this.db.tx({}, (c) =>
      c.query<Record<keyof PurgeResult, string>>('SELECT * FROM purge_expired_data()'),
    );
    const row = r.rows[0];
    return {
      refresh_tokens_deleted: Number(row.refresh_tokens_deleted),
      idempotency_keys_deleted: Number(row.idempotency_keys_deleted),
      import_staged_wiped: Number(row.import_staged_wiped),
      import_jobs_deleted: Number(row.import_jobs_deleted),
    };
  }

  private async safeRun(): Promise<void> {
    try {
      const res = await this.run();
      this.log.log(`retention sweep: ${JSON.stringify(res)}`);
    } catch (e) {
      this.log.error(`retention sweep failed: ${(e as Error).message}`);
    }
  }
}
